#!/bin/bash
# ===================================================================
# @file block-destructive-airtable.sh - sorts airtable MCP tool calls
# ===================================================================
# @description
# - fires before every MCP tool runs: judges the tool's name and input, never a Bash string
# - `never` is denied: any `delete_` tool, a new base, the secrets list, and automations
# - `backed` is denied unless a sealed backup of that base and table is under 60 minutes old
# - `backed` covers any `update_` or `publish_` tool, and `revert_action`
# - `free` passes in silence: reads, creates, and any tool on no list
# - never prompts: every verdict is a pass or an exit 2, so bypass mode changes nothing
# - a backup is a `MANIFEST.json` that `/airbender:backup` seals; this file only reads one
# - `--tiers <names>` prints the tier of each name, so ci and the skills read the rules from here
# - a browser or desktop tool is denied when its input names an airtable address
# - a click inside a tab already on airtable carries no address, so it passes unseen
# - a call counts as airtable when its server name says so, or its input carries an airtable id
# - the id test reads `baseId` shaped `app…` and `workspaceId` shaped `wsp…`, top level only
# - a renamed server's tool that carries neither id passes unseen, since nothing marks it airtable
# - every other MCP call exits at the scope test, so the tiers never judge another service's tools
# - self-contained on purpose: a manual install copies this one file and registers it
# @see plugins/operator/hooks/hooks.json

command -v jq >/dev/null 2>&1 || { echo "block-destructive-airtable: jq missing, refusing to run unguarded" >&2; exit 2; }

# how long a sealed backup opens the backed tier, in seconds
FRESH_SECONDS=3600

# the six tools denied by name; every other `never` tool is caught by its `delete_` prefix
tier_of() {
  case "$1" in
    create_base|list_secrets) echo never;;
    create_automation|update_automation|test_automation_webhook_trigger) echo never;;
    manage_automation_sections) echo never;;
    delete_*) echo never;;
    update_*|publish_*|revert_action) echo backed;;
    *) echo free;;
  esac
}

# ── TIERS ─── the rules as data, for ci and for /airbender:permissions ───────────────────────────
if [ "${1:-}" = "--tiers" ]; then
  shift
  for name in "$@"; do printf '%s\t%s\n' "$(tier_of "$name")" "$name"; done
  exit 0
fi

deny() { echo "blocked by block-destructive-airtable: $1" >&2; exit 2; }

INPUT=$(cat)
NAME=$(printf '%s' "$INPUT" | jq -r '.tool_name // .toolName // empty' 2>/dev/null) \
  || deny "the hook input is not json, so the call cannot be judged."

# ── SCOPE ─── airtable by server name, or by an airtable id in the input, whatever the server ────
is_airtable() {
  printf '%s' "$NAME" | grep -Eq '^mcp__.*[Aa]irtable.*__' && return 0
  printf '%s' "$INPUT" | jq -e '
    (.tool_input // .toolInput // {}) as $in
    | (($in.baseId // "") | tostring | test("^app[A-Za-z0-9]+$"))
      or (($in.workspaceId // "") | tostring | test("^wsp[A-Za-z0-9]+$"))
  ' >/dev/null 2>&1
}

if ! is_airtable; then
  # ── BROWSER ─── any string in a browser tool's input counts, whatever its url field is called ─
  if printf '%s' "$NAME" | grep -Eiq '^mcp__.*(chrome|browser|computer|playwright|puppeteer)'; then
    if printf '%s' "$INPUT" | jq -e '
      [(.tool_input // .toolInput // {}) | .. | strings] | any(test("airtable\\.com"; "i"))
    ' >/dev/null 2>&1; then
      deny "a browser tool may not open or type an airtable address, since no hook sees a click there. open it yourself."
    fi
  fi
  exit 0
fi

# the tool is the text after the last double underscore, whatever the server is called
TOOL="${NAME##*__}"
TIER=$(tier_of "$TOOL")

[ "$TIER" = "free" ] && exit 0

if [ "$TIER" = "never" ]; then
  deny "$TOOL is never run by an agent. do it yourself in airtable if you really mean to."
fi

# ── BACKED ─── an overwrite passes only behind a fresh, sealed backup of what it touches ────────
BASE=$(printf '%s' "$INPUT" | jq -r '(.tool_input // .toolInput // {}) | .baseId // empty')
TABLE=$(printf '%s' "$INPUT" | jq -r '(.tool_input // .toolInput // {}) | .tableId // empty')

# an id is checked by shape, since it becomes part of a path below
printf '%s' "$BASE" | grep -Eq '^app[A-Za-z0-9]+$' \
  || deny "$TOOL overwrites data and names no base id, so no backup can be matched to it."
if [ -n "$TABLE" ]; then
  printf '%s' "$TABLE" | grep -Eq '^tbl[A-Za-z0-9]+$' \
    || deny "$TOOL names its table by something other than a tbl id, so no backup can be matched."
fi

ROOT="${CLAUDE_PROJECT_DIR:-$(printf '%s' "$INPUT" | jq -r '.cwd // empty')}"
[ -n "$ROOT" ] || ROOT="$PWD"
NOW=$(date +%s)

# any sealed manifest for this base counts, so two tables backed up apart both stay open
for manifest in "$ROOT"/.construct/airbender/backup/*/MANIFEST.json; do
  [ -f "$manifest" ] || continue
  # a seal time in the future is not trusted, and one past the window is stale
  jq -e --arg base "$BASE" --arg table "$TABLE" --argjson now "$NOW" --argjson fresh "$FRESH_SECONDS" '
    (.base_id == $base)
    and ((.sealed_at | type) == "number")
    and (.sealed_at <= $now)
    and (($now - .sealed_at) < $fresh)
    and ($table == "" or ((.tables // {}) | has($table)))
  ' "$manifest" >/dev/null 2>&1 && exit 0
done

TARGET="$BASE${TABLE:+ $TABLE}"
deny "$TOOL overwrites data, and no backup of $TARGET under 60 minutes old exists. run the /airbender:backup sidecar first: backup.sh $TARGET"
