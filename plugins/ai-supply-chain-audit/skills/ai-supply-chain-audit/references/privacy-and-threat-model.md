# Privacy and threat model

## Privacy posture

The intended collection is local and metadata-focused. It should not require browser cookies, API tokens, password stores, private keys, or the contents of personal documents. Reports should redact or avoid sensitive values and minimize file content capture. The Markdown report minimizes component paths; the local inventory and last-run state retain selected local paths needed for evidence and must be treated as private local files.

Any network lookup is optional and must be disclosed before use. A hosted WebSearch-style special tool can offer contextual information, but it may not access private, authenticated, unindexed, dynamic, or blocked content. It does not prove local or remote artifact safety.

## Threats this can help surface

- Unexpected configuration changes in selected AI tool roots.
- Newly declared hooks, commands, MCP endpoints, extension metadata, or referenced scripts.
- Review-needed persistence, permission, command-line, or remote-endpoint indicators.
- Drift from an approved local baseline for selected static artifacts.

## Threats it does not prevent or prove

- It is a post-install monitor, not a universal pre-install gate.
- It cannot block every package installation, process launch, update, or remote request.
- Static inspection cannot prove runtime payloads, dynamically downloaded code, remote responses, network behavior, or future updates.
- Same-user local state is not tamper-resistant; a malicious or compromised process at that privilege can alter the tool, its task, state, or reports.
- It does not replace endpoint protection, code signing, package provenance controls, least privilege, or organizational incident response.

Use findings as review signals alongside those controls. A report with no findings means only that the selected static checks did not identify a configured issue at that time.
