# AI Supply-Chain Audit

AI Supply-Chain Audit is a consent-based static audit helper for local AI tool integrations on Windows. It inventories selected configuration and extension metadata, highlights review-needed static indicators, and records evidence without exposing secrets.

It supports scoped discovery for Codex, Claude Code, OpenCode, Gemini CLI, and VS Code. See [discovery coverage](plugins/ai-supply-chain-audit/skills/ai-supply-chain-audit/references/discovery-coverage.md) for the exact evidence categories and boundaries.

## What it is and is not

This repository is a local static-review and change-monitoring aid. It can help identify changed configuration, newly declared hooks, MCP endpoints, extension metadata, referenced scripts, and selected hashes in user-approved sources.

It is not malware prevention, antivirus, endpoint protection, a package-signing authority, or proof that an integration is safe. A clean report means only that the selected static checks found no configured issue at that time.

| Boundary | What it means |
| --- | --- |
| Post-install monitor | Any optional monitor observes selected local state after it has been set up. It is not a universal pre-install gate and cannot approve every artifact before use. |
| Static analysis | Configuration and files can be inspected, but this cannot prove a runtime payload, dynamic download, remote response, network behavior, or future update. |
| Same-user integrity | Local state, scheduled tasks, scripts, baselines, and reports can be changed by the same user or a higher-privilege actor. This tool is not tamper-resistant. |
| Hosted search | A hosted WebSearch-style special tool can miss private, unindexed, dynamic, personalized, blocked, or inaccessible content. No result is not a safety verdict. |

## Supported discovery

| Source | Examples of static evidence |
| --- | --- |
| Codex | Configuration, plugins, skills, hooks, MCP declarations, referenced scripts |
| Claude Code | Configuration, plugins, commands, hooks, MCP declarations, referenced files |
| OpenCode | Configuration, plugins, commands, MCP declarations, referenced files |
| Gemini CLI | Configuration, extension or MCP declarations, referenced files |
| VS Code | Selected extension metadata, workspace settings, AI-related configuration references |

Discovery is best-effort and version-dependent. Custom install locations, remote hosts, portable copies, enterprise policy, and inaccessible paths may be outside the selected scope. The audit reports missing or unreadable evidence as unknown rather than clean.

## Use

Start with a one-time, scoped audit. Review PowerShell help for the revision you installed before running any script, select only the tool families you want to inspect, and review the generated report and evidence. Do not run a discovered plugin, hook, MCP server, package installer, or script just because the audit found it.

From a standalone source checkout, the scripts live in `plugins/ai-supply-chain-audit/skills/ai-supply-chain-audit/scripts`. A one-time pipeline writes local evidence but does not register a scheduled task:

```powershell
$tool = '.\plugins\ai-supply-chain-audit\skills\ai-supply-chain-audit\scripts'
& "$tool\scan.ps1" -RunPipeline
```

Limit collection to selected products with `-Products`, for example `-Products Codex,Claude,OpenCode`. Add a nonstandard extension directory only with the explicit `-AdditionalRoots` parameter; the tool does not search arbitrary personal directories.

The first run reports `NO_BASELINE`; it does not silently trust the current machine. Review `%LOCALAPPDATA%\AI-SupplyChain-Audit\inventory.json`, then explicitly establish the baseline:

```powershell
& "$tool\compare.ps1" -UpdateBaseline
```

By default, local state is stored below `%LOCALAPPDATA%\AI-SupplyChain-Audit`: `inventory.json`, `baseline.json`, `comparison.json`, `reports\latest.md`, and `state\last-run.json`. The Markdown report minimizes component paths, but the local inventory records monitored paths and the last-run state records the local report location. Treat those files as private local evidence; do not publish them unchanged.

To validate a source checkout without registering a task, run:

```powershell
& "$tool\run-tests.ps1"
```

To deploy the tool to its default local state directory, run `& "$tool\install.ps1"`. Deployment parses the bundled PowerShell scripts and runs the synthetic tests before copying its allowlisted files. It does not register a task unless a scheduling switch is explicitly supplied.

Optional scheduling is explicit:

- **Daily** is the default schedule created by `install-task.ps1`.
- **Logon** monitoring is an independent opt-in through `-IncludeLogon`; it is never added by the Daily-only command.
- Schedule creation should verify the task and remove it if setup validation fails.

Scheduling requires a reviewed baseline. After deployment, run the deployed discovery, review `inventory.json`, and create the baseline with `compare.ps1 -UpdateBaseline`; then `install-task.ps1` creates Daily only. Append `-IncludeLogon` only to add the independent Logon task. As an explicit shortcut after review, `install.ps1 -InitializeBaseline -InstallDailyTask` initializes the current inventory and requests Daily monitoring. These tasks run as the current interactive user with least privilege and require neither an administrator account nor a stored password.

For the full setup, schedule, rollback, and uninstall model, read [installation and rollback](plugins/ai-supply-chain-audit/skills/ai-supply-chain-audit/references/installation-and-rollback.md). The installed scripts' PowerShell help is the source of truth for available parameters.

## Privacy

The intended collection is local and metadata-focused. Do not provide credentials, cookies, private keys, browser profiles, password stores, or personal-document contents to the tool. Reports should redact or omit sensitive values.

External lookups are optional and must be disclosed before use. Read [privacy and threat model](plugins/ai-supply-chain-audit/skills/ai-supply-chain-audit/references/privacy-and-threat-model.md) before broadening collection or enabling any network-assisted context gathering.

## Findings and remediation

Findings are review signals, not accusations or execution verdicts. Each finding should identify the observed source, indicator, time, and rationale. Start with reversible remediation: validate provenance, disable the affected integration in its host, remove an unneeded configuration, or remove a user-approved audit schedule. See the [false-positive policy](plugins/ai-supply-chain-audit/skills/ai-supply-chain-audit/references/false-positive-policy.md).

## Codex plugin

The plugin exposes the `ai-supply-chain-audit` skill. Use it to guide a scoped, evidence-backed review and to communicate limits clearly. It does not add hooks, MCP servers, background tasks, or network permissions merely by being installed.

To install with Codex, add the Git marketplace and then install the plugin:

```powershell
codex plugin marketplace add aa1237919core-alt/ai-supply-chain-audit
codex plugin add ai-supply-chain-audit@ai-supply-chain-audit
```

The marketplace resolves the plugin from `plugins/ai-supply-chain-audit`; source checkouts should keep that layout intact.

## Contributing and security

See [CONTRIBUTING.md](CONTRIBUTING.md) for development expectations and [SECURITY.md](SECURITY.md) for private security-reporting guidance. This project is available under the [MIT License](LICENSE).
