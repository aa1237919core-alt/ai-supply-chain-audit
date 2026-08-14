# Contributing

Contributions should preserve the tool's narrow, evidence-backed posture.

## Development expectations

- Keep discovery scoped to documented AI tool sources and user-approved roots.
- Do not add hidden persistence, hooks, MCP servers, automatic network access, or broad filesystem collection.
- Do not read, log, fixture, or commit credentials, cookies, private keys, browser profiles, or personal documents.
- Treat audit inputs and generated reports as untrusted data; do not execute discovered scripts, hooks, plugins, or commands during static collection.
- State uncertainty explicitly. Static evidence supports review findings, not claims of malware, safety, or runtime behavior.
- Keep Daily and Logon scheduling independently opt-in, verify setup, and preserve a narrow rollback path.

## Validation

Before opening a pull request, run the repository's PowerShell tests on Windows and confirm that PowerShell parsing succeeds. Validate the plugin manifest and skill metadata, including the absence of placeholder text. The GitHub Actions workflow performs the dependency-free checks available on `windows-latest`.

## Pull requests

Explain the user-visible behavior, consent boundary, files and data categories affected, test invocation, and evidence artifact. Update the applicable reference document when discovery coverage, privacy, scheduling, rollback, or false-positive behavior changes.
