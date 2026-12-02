#!/bin/bash
# ========================================================
# @file handover.sh - shared airbender sidecar scaffolding
# ========================================================
# @description
# - sourced by every `plugins/airbender/skills/*/*.sh`, so the family shares gitgud's output shape
# - copies gitgud's block emitters and `require_tools`, and none of its git helpers
# - the handover block is the deliverable: measured here, pasted and run by the user
# - the trigger block is the narrow exception: measured here, run by the trigger as a tool call
# - a sidecar never calls an MCP tool, since a bash command cannot reach an MCP server
# - the guard on every airtable tool call lives in operator's `block-destructive-airtable.sh`
# @see plugins/gitgud/shared/handover.sh, plugins/operator/hooks/pretooluse/block-destructive-airtable.sh

# ==============
# PREFLIGHT
# ==============
require_tools() {
  local tool
  for tool in "$@"; do
    if ! command -v "$tool" >/dev/null 2>&1; then
      echo "fatal: $tool is required" >&2; exit 1; fi
  done
}

# ==============
# RESOLUTION
# ==============
# resolves a handed-over path for the caller's cwd, returning nonzero so a dead path is omitted
airbender_path() {
  local rel="$1"
  # cloner: the caller's repo is this repo, so the tracked relative path resolves as written
  if [ -f "plugins/airbender/$rel" ]; then printf 'plugins/airbender/%s\n' "$rel"; return 0; fi
  # installer: the plugin sits outside the caller's repo, so only CLAUDE_PLUGIN_ROOT resolves
  if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && [ -f "${CLAUDE_PLUGIN_ROOT}/$rel" ]; then
    printf '%s/%s\n' "${CLAUDE_PLUGIN_ROOT}" "$rel"; return 0; fi
  return 1
}

# ==============
# OUTPUT
# ==============
# every sidecar prints these blocks, headed by its invocation name
telemetry_open() {
  printf '\n=== /%s telemetry ===\n' "$1"
}

telemetry_line() {
  printf '%s: %s\n' "$1" "$2"
}

# HANDOVER is the block the user pastes, so notes are comments and every line runs as written
handover_open() {
  printf '\n=== /%s handover ===\n' "$1"
}

# TRIGGER is the block the trigger runs itself; a step belongs here only if it adds safety
trigger_open() {
  printf '\n=== /%s trigger ===\n' "$1"
}

handover_note() {
  printf '# %s\n' "$1"
}

handover_cmd() {
  printf '%s\n' "$1"
}

block_close() {
  printf '=====================\n'
}
