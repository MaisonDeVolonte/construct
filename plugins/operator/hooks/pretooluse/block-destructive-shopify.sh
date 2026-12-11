#!/bin/bash
# ======================================================================================
# @file block-destructive-shopify.sh - denies shopify deletes, publishes and live pushes
# ======================================================================================
# @description
# - fires before a Bash call runs: judges only command strings that name shopify
# - denies `theme publish`, `theme delete`, `store delete`, `auth logout` and `app release`
# - denies `theme push` carrying a live, allow-live or publish flag: long, short, glued or `=`
# - denies the three env vars that set those flags, since no flag then appears in the command
# - denies a push whose flags it cannot read: a bare variable, or an environment with no clean toml
# - denies `app deploy` without `--no-release`, since a plain deploy releases to installed stores
# - denies an admin api DELETE, a `*Delete` or `themePublish` mutation, and a theme set to role main
# - reads a `--query-file` before `execute` or `bulk` runs it, and denies one it cannot open
# - list, info, check, pull, dev and a push to an unpublished theme all pass
# - a script's own calls never reach this check; block-untracked-exec covers them
# - silent (exit 0) for everything else, so ordinary work never pays more than one grep
# - self-contained on purpose: a manual install copies this one file and registers it
# @see plugins/operator/hooks/hooks.json, plugins/operator/hooks/pretooluse/block-destructive-git.sh

command -v jq >/dev/null 2>&1 || { echo "block-destructive-shopify: jq missing, refusing to run unguarded" >&2; exit 2; }

INPUT=$(cat)
CMD=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // .toolInput.command // empty')
CWD=$(printf '%s' "$INPUT" | jq -r '.cwd // empty')
[ -z "$CWD" ] && CWD=.

# nothing to inspect
[ -z "$CMD" ] && exit 0

deny() {
  jq -n --arg reason "blocked by block-destructive-shopify: $1. run it yourself if you really mean to." '{
    hookSpecificOutput: {
      hookEventName: "PreToolUse",
      permissionDecision: "deny",
      permissionDecisionReason: $reason
    }
  }'
  exit 0
}

# a backslash-continued command is one command, so every test reads it on one line
FLAT=$(printf '%s' "$CMD" | tr '\n' ' ')

has()  { printf '%s' "$FLAT" | grep -Eq -- "$1"; }
hasi() { printf '%s' "$FLAT" | grep -Eiq -- "$1"; }

# only strings naming shopify are judged
hasi 'shopify' || exit 0

# CLI spans from the cli word to the next separator, so an env prefix or npx cannot hide it
CLI='shopify[^;&|[:space:]]*[[:space:]]+([^;&|]*[[:space:]])?'
END='([^A-Za-z0-9_-]|$)'
MUTATION='([a-z][A-Za-z]*Delete|themePublish)([^A-Za-z]|$)'
ENVFLAG='SHOPIFY_FLAG_(LIVE|ALLOW_LIVE|PUBLISH)'

# resolves a path the command names against the directory the command runs in
resolve() { case "$1" in /*) printf '%s' "$1";; *) printf '%s/%s' "$CWD" "$1";; esac; }

# the env vars set a flag that never appears in the command
if has "${ENVFLAG}=" || has "(^|[^A-Za-z])(export|declare|typeset|env)[[:space:]]([^;&|]*[[:space:]])?${ENVFLAG}([^A-Za-z0-9_]|\$)"; then
  deny "an env var that sets a live, allow-live or publish flag"
fi

has "${CLI}theme[[:space:]:]+publish${END}" && deny "theme publish sets the live theme"
has "${CLI}theme[[:space:]:]+delete${END}"  && deny "theme delete cannot be undone"
has "${CLI}store[[:space:]:]+delete${END}"  && deny "store delete removes a dev store"
has "${CLI}auth[[:space:]:]+logout${END}"   && deny "auth logout deletes the development theme"
has "${CLI}app[[:space:]:]+release${END}"   && deny "app release ships a version to installed stores"

if has "${CLI}app[[:space:]:]+deploy${END}" && ! has '(^|[^A-Za-z0-9-])--no-release([^A-Za-z0-9-]|$)'; then
  deny "app deploy without --no-release ships a version to installed stores"
fi

# theme push: flags are read from the push to the end of the string, so a quoted `|` cannot hide one
SEG=$(printf '%s' "$FLAT" | grep -oE -- "${CLI}theme[[:space:]:]+push([^A-Za-z0-9_-].*|\$)" | head -1)
if [ -n "$SEG" ]; then
  if printf '%s' "$SEG" | grep -Eq -- '(^|[^A-Za-z0-9-])--(live|allow-live|publish)([^A-Za-z0-9-]|$)'; then
    deny "theme push with --live, --allow-live or --publish"
  fi

  # a short cluster such as -l or -nlp: only no-value flags may sit before the l, a or p
  if printf '%s' "$SEG" | grep -Eq -- "[[:space:]][\"']?-[djnu]*[alp]"; then
    deny "theme push with -l, -a or -p"
  fi

  # a variable may stand in for a value and not for a flag: -t "$ID" passes and $FLAGS does not
  OWN=$(printf '%s' "$SEG" | sed -E 's/[;&|].*//')
  VALUE="(--(theme|store|path|only|ignore|password|listing|development-context|environment)|-[tsoxce])"
  BARE=$(printf '%s' "$OWN" | sed -E "s/${VALUE}[[:space:]=]+[\"']?[\$][{]?[A-Za-z_][A-Za-z0-9_]*[}]?[\"']?//g")
  if printf '%s' "$BARE" | grep -q '[$`]'; then
    deny "theme push with a flag this check cannot read"
  fi

  # an environment reads its flags from shopify.theme.toml, so the toml is read here first
  if printf '%s' "$SEG" | grep -Eq -- "[[:space:]][\"']?(-[adjlnpu]*e|--environment)" || has 'SHOPIFY_FLAG_ENVIRONMENT'; then
    DIRS="$CWD"
    P=$(printf '%s' "$SEG" | grep -oE -- "--path[[:space:]=]+[\"']?[^[:space:]\"']+" | head -1 | sed -E "s/--path[[:space:]=]+[\"']?//")
    [ -n "$P" ] && DIRS="$DIRS
$(resolve "$P")"
    FOUND=0
    while IFS= read -r dir; do
      toml="$dir/shopify.theme.toml"
      [ -r "$toml" ] || continue
      FOUND=1
      if grep -Eiq "^[[:space:]]*[\"']?(live|allow[-_]?live|publish)[\"']?[[:space:]]*=[[:space:]]*[\"']?(true|1)" "$toml"; then
        deny "theme push with an environment whose toml sets live, allow-live or publish"
      fi
    done <<EOF
$DIRS
EOF
    [ "$FOUND" -eq 0 ] && deny "theme push with an environment whose shopify.theme.toml this check cannot read"
  fi
fi

# execute and bulk run graphql through the cli: the query is read inline or from its file
if has "${CLI}(store|app)[[:space:]:]+(execute|bulk)${END}"; then
  has "$MUTATION" && deny "a delete or themePublish mutation through the cli"
  for qf in $(printf '%s' "$FLAT" | grep -oE -- "--query-file[[:space:]=]+[\"']?[^[:space:]\"']+" | sed -E "s/--query-file[[:space:]=]+[\"']?//"); do
    qf=$(resolve "$qf")
    [ -r "$qf" ] || deny "a query file this check cannot read"
    grep -Eq -- "$MUTATION" "$qf" && deny "a query file holding a delete or themePublish mutation"
  done
fi

# the admin api reached directly, by curl or wget or httpie or inline code
if hasi '/admin/api'; then
  D='[Dd][Ee][Ll][Ee][Tt][Ee]'
  if has "(^|[[:space:]])(-[A-Za-z]*X|--request|--method)[[:space:]=]*[\"']?${D}([^A-Za-z]|\$)" \
     || has "(^|[[:space:]])(http|https|xh|xhs)[[:space:]]+${D}([[:space:]]|\$)"; then
    deny "a DELETE against the shopify admin api"
  fi
  if has "(^|[[:space:]])(-[A-Za-z]*X|--request|--method)[[:space:]=]*[\"']?[\$\`]"; then
    deny "a variable request method against the shopify admin api"
  fi
  if hasi "\.delete[[:space:]]*\(" \
     || hasi "method[\"']?[[:space:]]*[:=][[:space:]]*[\"']?delete([^A-Za-z]|\$)" \
     || hasi "request[[:space:]]*\([[:space:]]*[\"']delete[\"']" \
     || hasi 'method-override'; then
    deny "inline code or a header sending DELETE to the shopify admin api"
  fi
  has "$MUTATION" && deny "a delete or themePublish mutation against the shopify admin api"

  # the rest api publishes a theme by writing role main onto it
  hasi "role[^A-Za-z]{1,8}main([^A-Za-z]|\$)" && deny "a request that sets a theme to role main"
fi

exit 0
