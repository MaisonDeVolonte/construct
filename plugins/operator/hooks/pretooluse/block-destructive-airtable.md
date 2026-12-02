---
name: block-destructive-airtable
description: sorts each airtable MCP tool call into never, backed or free, so an agent never deletes and overwrites only after a backup
---

**deletes are denied, overwrites need a fresh backup, everything else passes:** the tool's name is checked
- depends on no sibling plugin; one self-contained file plus `jq`
- fires on any MCP tool whose server name holds `airtable`, and never on a Bash call
- `never` is denied: any `delete_` tool, `create_base`, `list_secrets`, and the three automation tools
- `backed` covers any `update_` or `publish_` tool, and `revert_action`
- a `backed` call passes only when a sealed backup of its base and table is under 60 minutes old
- `free` passes in silence: reads, creates, and any tool on no list
- never prompts: each verdict is a pass or an exit 2, so bypass mode changes nothing
- the deny reason names the backup command, so an agent can take the backup and retry
- a new delete tool is denied by its prefix; a destructive tool under a new verb passes as free
- `--tiers <names>` prints the tier of each name, for `/airbender:permissions`
- which bases an agent reaches is set in airtable, since the grant mirrors the account's role
- a browser or desktop tool is denied when its input names an airtable address, typed or opened
- a click inside a tab already on airtable carries no address, so it passes unseen
- so stay signed out of your admin account in any browser profile an agent can drive
- re-authorize the server only from a profile signed in as the machine account alone
- after any re-authorization, check the grant's base list on airtable's integrations page
- a server whose name lacks `airtable` passes unseen
- costs one process spawn per airtable or browser tool call, and nothing on any other call
