# Discovery coverage

The audit is a Windows-focused, best-effort static review. It examines only sources the user selects or the tool's documented standard roots. It does not recursively search a drive, inspect private document folders, or execute a discovered component.

## Supported sources

| Tool family | Static evidence in scope | Not inferred from collection |
| --- | --- | --- |
| Codex | User and project configuration, plugin metadata, skill metadata, hook and MCP declarations, referenced script paths | Whether a plugin or hook actually ran, or what it did at runtime |
| Claude Code | User and project configuration, plugin metadata, hooks, commands, MCP declarations, and referenced files | Permission prompts accepted in another session or runtime behavior |
| OpenCode | User and project configuration, plugin and command metadata, MCP declarations, and referenced files | Plugin code execution, tool calls, or remote service behavior |
| Gemini CLI | User and project configuration, extension or MCP declarations, and referenced files | Extension execution, remote model behavior, or account state |
| VS Code | Selected extension metadata, workspace settings, and AI-related configuration references | Editor session state, extension activation, or content from unrelated workspaces |

The exact files available differ by product version, installation method, permissions, and user-selected roots. Missing data, parse failures, or inaccessible locations are reported as `unknown`, `not collected`, or `access denied`; they are never treated as a clean result.

Use `-Products` to select only requested product families: `Codex`, `Claude`, `OpenCode`, `Gemini`, `VSCode`, `Audit`, and `ScheduledTasks`. Use `-AdditionalRoots` only for directories the user explicitly placed in scope; those roots remain limited to recognized manifest filenames.

## What the static review can collect

- Product, plugin, extension, and package metadata when available.
- Declarative configuration for hooks, commands, MCP servers, and automation.
- Referenced local script paths and selected content hashes.
- Suspiciously broad command, persistence, permission, or remote-endpoint indicators that need human review.
- Optional before-and-after snapshots for selected local sources.

Collection must avoid credential values and protected stores. An indication that a configuration refers to a credential may be reported without reading or displaying the value.

## Collection boundaries

The audit does not claim coverage of every installation path. Portable installs, custom directories, enterprise-managed policy, containerized tools, remote development hosts, and newly introduced product layouts may be outside a selected scan. Add such a root only after the user explicitly approves it.

Hosted WebSearch-style special tools may be useful for contextual research, but they are not a local file scanner and can miss content that is unindexed, gated, personalized, dynamic, blocked, or unavailable to the tool. Do not use a lack of search results as evidence that an artifact is benign.
