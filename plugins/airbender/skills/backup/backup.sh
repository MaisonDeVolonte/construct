#!/bin/bash
# ====================================================
# @file backup.sh - sealed export of one airtable base
# ====================================================
# @description
# PAIR
# - sidecar for `/airbender:backup` — exports a base to disk, verifies it, then seals it
# - the export never passes through an agent's context: curl writes each page straight to disk
# - reads only: every request is a GET, so a backup can never change the base it copies
# EXPORT
# - the whole base by default: every row and the full schema of every table, formula text included
# - `--tables <tblId,...>` or bare tbl ids narrow it, since each 100 rows cost one api call
# - one folder per run: `<stamp>-<base-slug>-<appId>`, readable in a listing and unique by its id
# - one pair of files per table: `<table-slug>.<tblId>.json` and `<table-slug>.<tblId>.fields.json`
# - a name is slugged for the path and its id rides beside it, so a rename breaks nothing
# SEAL
# - `MANIFEST.json` is written last, after every file is re-read and its row count checked
# - a run that dies early leaves no manifest, so the guard never reads half an export as a backup
# - `block-destructive-airtable.sh` opens an overwrite only behind a manifest under 60 minutes old
# LIMITS
# - a backup holds rows and schema only: no attachments, views, automations or interfaces
# - an attachment cell keeps its url, and airtable expires that url within hours
# - the folder is gitignored with the rest of `.construct/`, since a table can hold personal data
# @see plugins/airbender/skills/backup/SKILL.md, plugins/airbender/shared/handover.sh, plugins/operator/hooks/pretooluse/block-destructive-airtable.sh

set -euo pipefail

# the doc's own '## Help' section owns the output, so this prints a marker and no usage text
case " $* " in *" --help "*|*" -h "*) echo "help: requested"; exit 0;; esac

# the smoke case proves this file parses and its guards return, and runs no step of the skill
case " $* " in *" --test "*) echo "test: ok"; exit 0;; esac

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" 2>/dev/null && pwd || true)
SHARED=$(cd "$HERE/../../shared" 2>/dev/null && pwd || true)
if [ ! -f "$SHARED/handover.sh" ]; then
  echo "fatal: no plugins/airbender/shared/handover.sh reachable from this sidecar" >&2; exit 1; fi
# shellcheck source=../../shared/handover.sh
. "$SHARED/handover.sh"

require_tools curl jq shasum date

API="https://api.airtable.com/v0"
PAGE_SIZE=100
# airtable allows 5 requests a second per base, so a pause between pages stays well under it
PAUSE=0.25

# ==============
# ARGUMENTS
# ==============
BASE=""
WANTED=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --tables) shift; WANTED="$WANTED,${1:-}";;
    --tables=*) WANTED="$WANTED,${1#--tables=}";;
    app*) BASE="$1";;
    tbl*) WANTED="$WANTED,$1";;
    *) echo "fatal: unknown argument '$1'; pass a base id, then optional tbl ids" >&2; exit 1;;
  esac
  shift
done

# an id is checked by shape, since it becomes part of a url and a path below
if ! printf '%s' "$BASE" | grep -Eq '^app[A-Za-z0-9]+$'; then
  echo "fatal: pass the base id first, such as appXXXXXXXXXXXXXX" >&2; exit 1; fi
WANTED=$(printf '%s' "$WANTED" | tr ',' '\n' | grep -v '^$' | sort -u || true)
while IFS= read -r id; do
  [ -z "$id" ] && continue
  if ! printf '%s' "$id" | grep -Eq '^tbl[A-Za-z0-9]+$'; then
    echo "fatal: '$id' is not a table id; --tables takes tbl ids, never names" >&2; exit 1; fi
done <<WANTED_LIST
$WANTED
WANTED_LIST

if [ -z "${AT_TOKEN_OPERATOR:-}" ]; then
  echo "fatal: AT_TOKEN_OPERATOR is unset, so no request can authenticate" >&2; exit 1; fi

# ==============
# REQUESTS
# ==============
CALLS=0

# one GET, written straight to a file; a 429 waits out airtable's 30 second penalty and retries
fetch() {
  local url=$1 out=$2 code
  for _ in 1 2 3; do
    CALLS=$((CALLS + 1))
    code=$(curl -sS -o "$out" -w '%{http_code}' \
      -H "Authorization: Bearer $AT_TOKEN_OPERATOR" "$url") || code=000
    case "$code" in
      200) return 0;;
      429) sleep 31;;
      *) break;;
    esac
  done
  echo "fatal: GET ${url%%\?*} answered $code" >&2
  jq -r '.error | if type == "object" then "\(.type): \(.message)" else . end' "$out" >&2 2>/dev/null || true
  return 1
}

# lowercase, every run of other characters becomes one hyphen, so `/faqs/` is a safe file name
slug() {
  local s
  s=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+//; s/-+$//')
  printf '%s' "${s:-unnamed}"
}

# ==============
# DESTINATION
# ==============
# the guard reads from the project root, so the export lands there from any subdirectory
ROOT="${CLAUDE_PROJECT_DIR:-$(git rev-parse --show-toplevel 2>/dev/null || pwd)}"
BACKUPS="$ROOT/.construct/airbender/backup"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/airbender-backup.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# ==============
# SCHEMA
# ==============
# the base's name comes from the bases list, which pages by offset like every other list
BASE_NAME=""
OFFSET=""
while :; do
  fetch "$API/meta/bases${OFFSET:+?offset=$OFFSET}" "$WORK/bases.json"
  BASE_NAME=$(jq -r --arg id "$BASE" '.bases[]? | select(.id == $id) | .name' "$WORK/bases.json")
  [ -n "$BASE_NAME" ] && break
  OFFSET=$(jq -r '.offset // empty' "$WORK/bases.json")
  [ -z "$OFFSET" ] && break
done
if [ -z "$BASE_NAME" ]; then
  echo "fatal: $BASE is not among the bases this token can read" >&2; exit 1; fi

fetch "$API/meta/bases/$BASE/tables" "$WORK/schema.json"
TABLE_TOTAL=$(jq '.tables | length' "$WORK/schema.json")

# every wanted id must exist, since a typo would otherwise seal a backup missing that table
while IFS= read -r id; do
  [ -z "$id" ] && continue
  if ! jq -e --arg id "$id" 'any(.tables[]; .id == $id)' "$WORK/schema.json" >/dev/null; then
    echo "fatal: $id is not a table of $BASE" >&2; exit 1; fi
done <<WANTED_LIST
$WANTED
WANTED_LIST

STAMP=$(date -u +%Y-%m-%dT%H%M%SZ)
DEST="$BACKUPS/$STAMP-$(slug "$BASE_NAME")-$BASE"
if [ -e "$DEST" ]; then
  echo "fatal: $DEST already exists, refusing to overwrite a backup" >&2; exit 1; fi
mkdir -p "$DEST"

# ==============
# TABLES
# ==============
: > "$WORK/tables.jsonl"
TABLE_COUNT=0
RECORD_TOTAL=0

while IFS=$'\t' read -r TABLE_ID TABLE_NAME; do
  [ -z "$TABLE_ID" ] && continue
  if [ -n "$WANTED" ] && ! printf '%s\n' "$WANTED" | grep -qx "$TABLE_ID"; then continue; fi

  STEM="$(slug "$TABLE_NAME").$TABLE_ID"

  # the full schema of this table: every field, its type and options, so formula text rides along
  jq --arg id "$TABLE_ID" '.tables[] | select(.id == $id)' "$WORK/schema.json" \
    > "$DEST/$STEM.fields.json"

  # rows arrive 100 to a page; each page is appended as lines, then folded into one array
  : > "$WORK/rows.jsonl"
  OFFSET=""
  while :; do
    fetch "$API/$BASE/$TABLE_ID?pageSize=$PAGE_SIZE${OFFSET:+&offset=$OFFSET}" "$WORK/page.json"
    jq -c '.records[]' "$WORK/page.json" >> "$WORK/rows.jsonl"
    OFFSET=$(jq -r '.offset // empty' "$WORK/page.json")
    [ -z "$OFFSET" ] && break
    sleep "$PAUSE"
  done
  jq -s '.' "$WORK/rows.jsonl" > "$DEST/$STEM.json"

  # verified by re-reading what landed: the file must parse and hold every row that was fetched
  FETCHED=$(grep -c . "$WORK/rows.jsonl" || true)
  LANDED=$(jq 'length' "$DEST/$STEM.json")
  if [ "$FETCHED" != "$LANDED" ]; then
    echo "fatal: $TABLE_ID fetched $FETCHED rows and wrote $LANDED; no manifest was sealed" >&2; exit 1; fi

  SHA=$(shasum -a 256 "$DEST/$STEM.json" | awk '{print $1}')
  FIELDS_SHA=$(shasum -a 256 "$DEST/$STEM.fields.json" | awk '{print $1}')
  jq -cn --arg id "$TABLE_ID" --arg name "$TABLE_NAME" --argjson records "$LANDED" \
    --arg file "$STEM.json" --arg sha "$SHA" \
    --arg fields "$STEM.fields.json" --arg fields_sha "$FIELDS_SHA" '
    {name: $name, records: $records, file: $file, sha256: $sha} as $rows
    | {($id): ($rows + {fields_file: $fields, fields_sha256: $fields_sha})}
  ' >> "$WORK/tables.jsonl"

  TABLE_COUNT=$((TABLE_COUNT + 1))
  RECORD_TOTAL=$((RECORD_TOTAL + LANDED))
done < <(jq -r '.tables[] | [.id, .name] | @tsv' "$WORK/schema.json")

if [ "$TABLE_COUNT" -eq 0 ]; then
  echo "fatal: $BASE has no tables to export; no manifest was sealed" >&2; exit 1; fi

# the harness can drop its own bookkeeping beside a written file, and a backup holds none of it
STRAY=$(find "$DEST" -name '.cc-writes' | grep -c . || true)
if [ "$STRAY" -gt 0 ]; then
  echo "fatal: $STRAY .cc-writes entries landed in $DEST; no manifest was sealed" >&2; exit 1; fi

# ==============
# SEAL
# ==============
# written last and moved into place whole, so a reader never finds half a manifest
SEALED_AT=$(date +%s)
SCOPE=full
[ -n "$WANTED" ] && SCOPE=partial
jq -s --arg base "$BASE" --arg name "$BASE_NAME" --arg scope "$SCOPE" \
  --argjson sealed "$SEALED_AT" --arg stamp "$STAMP" --argjson total "$TABLE_TOTAL" '
  {
    base_id: $base,
    base_name: $name,
    sealed_at: $sealed,
    sealed_at_utc: $stamp,
    scope: $scope,
    tables_in_base: $total,
    not_included: ["attachments", "views", "automations", "interfaces"],
    tables: (add // {})
  }' "$WORK/tables.jsonl" > "$WORK/MANIFEST.json"
mv "$WORK/MANIFEST.json" "$DEST/MANIFEST.json"

SIZE=$(du -sh "$DEST" | awk '{print $1}')

telemetry_open airbender:backup
telemetry_line "backup location" "${DEST#"$ROOT"/}"
telemetry_line "base" "$BASE_NAME ($BASE)"
telemetry_line "scope" "$SCOPE, $TABLE_COUNT of $TABLE_TOTAL table(s)"
telemetry_line "records" "$RECORD_TOTAL"
telemetry_line "api calls" "$CALLS"
telemetry_line "snapshot size" "$SIZE"
telemetry_line "sealed at" "$STAMP"
telemetry_line "opens overwrites until" "$(date -u -r $((SEALED_AT + 3600)) +%Y-%m-%dT%H%M%SZ 2>/dev/null || echo "60 minutes after the seal")"
telemetry_line "not included" "attachments, views, automations, interfaces"
telemetry_line "verified" "every table re-read, row counts match, sha256 recorded"

while IFS=$'\t' read -r id name records file; do
  telemetry_line "table" "$id | $records row(s) | $name | $file"
done < <(jq -r '.tables | to_entries[] | [.key, .value.name, .value.records, .value.file] | @tsv' "$DEST/MANIFEST.json")

# a restore is handed over as a read, never run: writing rows back is an overwrite like any other
handover_open airbender:backup
handover_note "the backup is sealed; nothing below runs unless you paste it"
handover_note "read what it holds:"
handover_cmd "jq . '${DEST#"$ROOT"/}/MANIFEST.json'"
handover_note "prove a file is unchanged since the seal by comparing against the manifest's sha256:"
handover_cmd "shasum -a 256 '${DEST#"$ROOT"/}'/*.json"
block_close
