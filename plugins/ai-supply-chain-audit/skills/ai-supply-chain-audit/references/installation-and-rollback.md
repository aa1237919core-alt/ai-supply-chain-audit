# Installation and rollback

Installation is opt-in. Reviewing this repository, using the Codex skill, and running a one-time static audit do not create a scheduled task or background monitor.

## Before installation

1. Review the repository and choose the local install directory.
2. Decide which tool families and standard roots may be collected.
3. Decide whether to use one-time collection only, the Daily monitor, the independent Logon monitor, or both schedules.
4. Keep any audit state and reports in a directory the user can review and back up.

The setup scripts expose their parameters through PowerShell help. Use help from the installed revision as the authoritative invocation. In this marketplace repository they are in `plugins/ai-supply-chain-audit/skills/ai-supply-chain-audit/scripts`; a deployed copy is stored under the selected state root.

The default state root is `%LOCALAPPDATA%\AI-SupplyChain-Audit`. It contains the local inventory, baseline, comparison, report, last-run state, deployed scripts, generated policy, and time-stamped deployment backups. These artifacts are local evidence, not files to publish: the inventory records monitored paths and `last-run.json` records the local report location. The generated Markdown report minimizes component paths.

To run a one-time static pipeline without creating a task, use `scan.ps1 -RunPipeline`. It creates local output under the selected state root. To deploy the allowlisted files, use `install.ps1`; deployment parses all bundled scripts and runs the synthetic tests before copying files. Neither command schedules a task without its explicit scheduling switch.

## Scheduling choices

| Choice | Default | Purpose | Important limit |
| --- | --- | --- | --- |
| One-time audit | No schedule | Collect static evidence when manually invoked | No ongoing change detection |
| Daily monitor | Opt-in; `install-task.ps1` creates Daily by default | Compare selected local state once per day | Detects state after installation; it cannot approve an artifact before every possible use |
| Logon monitor | Separate opt-in choice | Run an independent scan at user logon | It is not implied by Daily and is not a real-time execution gate |

Scheduling requires a reviewed `baseline.json`. Run deployed discovery, review `inventory.json`, and then run `compare.ps1 -UpdateBaseline` before `install-task.ps1`. The direct task installer creates Daily only; `install-task.ps1 -IncludeLogon` explicitly adds Logon. `install.ps1 -InitializeBaseline -InstallDailyTask` is an explicit shortcut only after the user has decided to accept the current inventory. The tasks use the current interactive user with least privilege, an absolute PowerShell executable and scan-script path, and do not require an administrator account or stored password.

Daily and Logon schedules are independent task definitions. Daily-only setup must not silently create a Logon trigger. Schedule setup verifies the task after creation and rolls back a failed registration; when adding Logon to an existing successful Daily registration, a Logon failure preserves the verified Daily task.

## Rollback and uninstall

Use `remove-task.ps1` for the selected schedule. With no switch it removes Daily only; add `-IncludeLogon` to remove the independent Logon task as well. A complete removal should:

1. Remove only the named audit task or tasks created by this tool.
2. Confirm that those named tasks no longer exist.
3. Preserve reports and state by default so the user can retain evidence.
4. Remove reports and state only after an explicit, separately confirmed request.

The tool does not establish tamper resistance. A process running as the same user can change its install directory, scheduled task, state, or reports; an administrator has broader control. For stronger assurance, use separate account, endpoint-management, code-signing, or offline evidence controls appropriate to the environment.
