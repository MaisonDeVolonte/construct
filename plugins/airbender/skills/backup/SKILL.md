---
name: backup
model: opus
effort: high
license: MIT
compatibility: requires bash, curl, jq
description: export one airtable base to a sealed folder before an overwrite (saves backup to .construct/)
argument-hint: "[--help] <appId> [tblId ...] [--tables <tblId,...>] [--test]"
disable-model-invocation: true
metadata:
  artifact: .construct/airbender/backup/
---

# Instructions

## Telemetry
```!
"${CLAUDE_PLUGIN_ROOT}"/skills/backup/backup.sh $ARGUMENTS
echo "sidecar exit: $?"
```
- `help: requested` → the run was refused before it started; `## Help` below is the whole turn
- it already ran, so there is no command to issue
- fail (`sidecar exit` > 0) → abort and report: "<raw terminal error>"
- a failed run sealed no manifest, so STOP and never continue into the overwrite it was taken for
- success (`sidecar exit` = 0) → continue to step 1

1. report the backup, then the handover block, then STOP
    ```text
    - /airbender:backup telemetry data

    - the backup is sealed and verified: [backup location]
      - [base], [scope]
      - [records] record(s) across the exported table(s), [api calls] api call(s)
      - overwrites of these tables are open until [opens overwrites until]
    ```
    - name the location in full, so the user can find it without re-running this trigger
    - list every `table` row, since a partial backup opens overwrites for those tables only
    - say what `not included` names: a restore from this folder cannot bring those back
    - an attachment cell holds a url that airtable expires within hours, so say the files are absent
    - never open an exported table file to summarise it, since its rows stay out of this context
    - the folder is gitignored with the rest of `.construct/`, since a table can hold personal data
    - IF `scope` reads `partial`, name the tables left out by count: `tables in base` minus exported
    - close with the `=== /airbender:backup handover ===` block as one copy-paste bash block

## the shape
> the folder this skill writes; `block-destructive-airtable.sh` reads only its manifest

```text
.construct/airbender/backup/
  <stamp>-<base-slug>-<appId>/
    MANIFEST.json
    <table-slug>.<tblId>.json
    <table-slug>.<tblId>.fields.json
```

- the stamp is utc, `YYYY-MM-DDTHHMMSSZ`, so folders sort oldest first
- a slug is the name lowercased with every other run of characters turned into one hyphen
- the id rides in every name, so renaming a base or a table in airtable breaks nothing
- `<tblId>.json` is an array of the table's records, exactly as the api returned them
- `<tblId>.fields.json` is the table's schema: every field, its type and its options, formulas included
- `MANIFEST.json` is written last, and a folder without one is a failed run to delete

| manifest key | holds |
|---|---|
| `base_id` | the `app` id the guard matches on |
| `base_name` | the base's name when it was sealed |
| `sealed_at` | the seal time in epoch seconds, which the guard compares against its 60 minute window |
| `scope` | `full`, or `partial` when tables were named |
| `tables` | one entry per `tbl` id: `name`, `records`, `file`, `sha256`, `fields_file`, `fields_sha256` |
| `not_included` | what no backup holds: attachments, views, automations, interfaces |

## Help
> IF the invocation carries `--help` or `-h`, this section is the whole turn:

```text
SKILL: /plugin:name
DESCRIPTION: <the `description` frontmatter, verbatim>
POSTURE: <the readme index's keyword for this skill>
FLAGS:
- --flag: <what it changes, in the telemetry bullet's own words>
ARGUMENTS:
- <arg>: <what it names>
ARTIFACT: <the `metadata.artifact` path, or none>
OUTPUT: <what lands in the turn: an audit entry, a handover block, an inline report>
SPEC: <this doc's own path>
```

- every field prints, in this order; one with nothing to say prints `none`
- every value is COPIED from the source named beside it, never composed fresh
- ask what they are actually trying to do, and what they have already tried
- name the flag or the sibling skill that fits their answer, then STOP
- run no step, write no file, and never fall through to step 1

## Subagent Style
```!
awk 'NR>1 && /^---$/ {p=1; next} p' "${CLAUDE_PLUGIN_ROOT}/subagent-styles/operator.md"
```
