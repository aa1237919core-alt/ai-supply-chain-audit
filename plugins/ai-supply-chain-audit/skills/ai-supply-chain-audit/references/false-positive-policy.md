# False-positive policy

Static signals are not malware verdicts. A review-needed finding must name the observed indicator, the source, and why it matters; it must not claim intent or execution that the audit did not observe.

## Classification

| Classification | Meaning | Recommended response |
| --- | --- | --- |
| Informational | Observable metadata worth recording, with no policy concern by itself | Keep as inventory context |
| Review needed | A static indicator needs owner validation or a narrower policy decision | Inspect the referenced configuration or package provenance |
| High concern | Multiple corroborating static indicators or a clear policy violation | Pause the affected integration and investigate through approved controls |
| Unknown | Evidence is missing, inaccessible, malformed, or out of scope | Do not treat as clean; collect only with explicit approval |

## Quality rules

- Deduplicate equivalent evidence so a single configuration does not inflate severity.
- Preserve source and time context; an old baseline is not proof of current state.
- Offer reversible remediation first, such as disabling an integration in its host or removing a user-approved audit schedule.
- If a finding is disputed, retain the evidence and record the reason for downgrading or suppressing it.
- Never suppress a finding solely because a hosted search tool returns no result.
