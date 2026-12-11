---
name: block-destructive-shopify
description: denies shopify theme deletes, publishes and live pushes, so the live store stays the user's
---

**reads and unpublished pushes pass; deletes, publishes and live pushes go back to the user:** the whole string is checked
- depends on no sibling plugin; one self-contained file plus `jq`
- judges only a string that names shopify, so every other command costs one grep
- denies `theme publish`, `theme delete`, `store delete`, `auth logout` and `app release` outright
- denies `theme push` with `--live`, `--allow-live` or `--publish`, and the short `-l`, `-a` and `-p`
- a glued cluster such as `-nlp` and an `=` form such as `--live=true` are both read
- denies `SHOPIFY_FLAG_LIVE`, `SHOPIFY_FLAG_ALLOW_LIVE` and `SHOPIFY_FLAG_PUBLISH` when a string sets one
- a bare variable such as `$FLAGS` is denied on a push, while a variable value such as `-t "$ID"` passes
- `--environment` is denied unless `shopify.theme.toml` is readable and sets no live key
- `app deploy` passes only with `--no-release`
- on the admin api it denies DELETE, any `*Delete` or `themePublish` mutation, and a theme set to role `main`
- a `--query-file` is read before `execute` or `bulk` runs it, and one it cannot open is denied
- a flag test runs from the push to the end of the string, so `push -u && ls -la` is denied too
- a script's own calls never reach this check; `block-untracked-exec` covers them inside a git repo
