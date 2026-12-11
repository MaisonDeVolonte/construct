---
name: block-destructive-airtable
description: sorts each airtable MCP tool call into never, backed or free, so an agent never deletes and overwrites only after a backup
---

**deletes are denied, overwrites need a fresh backup, everything else passes:** the tool's name is checked
- depends on no sibling plugin; one self-contained file plus `jq`
- fires on every MCP tool call, and never on a Bash call
- a call counts as airtable by its server name, or by an airtable id in its input
- the id test reads `baseId` shaped `app…` and `workspaceId` shaped `wsp…`, top level only
- every other MCP call exits at that test, so no other service's tools are sorted into tiers
- `never` is denied: any `delete_` tool, `create_base`, `list_secrets`, and the four automation tools
- `backed` covers any `update_` or `publish_` tool, and `revert_action`
- a `backed` call passes only when a sealed backup of its base and table is under 60 minutes old
- `free` passes in silence: reads, creates, and any tool on no list
- never prompts: each verdict is a pass or an exit 2, so bypass mode changes nothing
- the deny reason names the backup command, so an agent can take the backup and retry
- a new delete tool is denied by its prefix; a destructive tool under a new verb passes as free
- `--tiers <names>` prints the tier of each name, for `/airbender:permissions`
- which bases an agent reaches is set in airtable, since the grant mirrors the account's role
- a browser or desktop tool is denied when its input names an airtable address, typed or opened
- a doc or mail tool may mention the address, since only browser and desktop tool names are read
- a click inside a tab already on airtable carries no address, so it passes unseen
- so stay signed out of your admin account in any browser profile an agent can drive
- re-authorize the server only from a profile signed in as the machine account alone
- after any re-authorization, check the grant's base list on airtable's integrations page
- a renamed server's tool that carries neither id passes unseen
- costs one process spawn per MCP tool call, which is unmeasured
