---
name: mobi-dependency-maintenance
description: Use for Mobi dependency assessment, local resume, packet review, historical replay, and read-only Renovate parity checks.
---

# Mobi dependency maintenance

Follow `AGENTS.md` in the active Mobi checkout. Read the
[release assessment guide](../../../docs/maintenance/release-assessment.md)
for command options and the
[review playbook](../../../docs/maintenance/dependency-review-playbook.md)
for evidence and approval rules. Run commands from the owning checkout using
`./scripts/dev/dependency_updates.sh`. The CLI also runs directly for maintainers.

## Select the operation

| Request | CLI arguments |
| --- | --- |
| Inspect current declarations | `assess-releases --inventory-only` |
| Review the local queue and optional follow-ups | `assess-releases --queue-only --markdown` |
| Plan a coupled tuple offline | `assess-releases --plan-candidate-set NAME=VERSION,NAME=VERSION` |
| Check an existing run | `release-assessment-status RUN_ID` |
| Continue a matching interrupted run | `resume-release-assessment RUN_ID` |
| Verify a packet against its owning source and current evidence policy | `verify-release-assessment REPORT_JSON` |
| Replay the retained Kotlin assessment | `replay-release-assessment REPORT_JSON` or `replay-release-assessment --source-impact REPORT_JSON` |
| Compare against retained Renovate declarations | `shadow-renovate BASELINE_JSON` |

For qualification, use the guide's selection that matches the approved scope.
Keep one run and one patch per candidate or coupled tuple. Supply the actual
Swift or Bundler solver lock when the selected path requires it. Use status
before resuming and preserve the original run ID, deadline and provider budget.
Resolve source or evidence drift before proceeding. Use retained packets or
controlled inputs while the new-release assessment prerequisite is unmet. The
[completion matrix](../../../docs/maintenance/maintenance-completion.md)
tracks the remaining automation requirements.

## Review one packet

Read the sealed `report.json`, its `summary.md` and `queue.json` when present.
Report the exact baseline and candidate tuple, patch digest, practical benefit
and cost, paired validation and cleanup, and a short list of unresolved
blockers. Distinguish an inconclusive baseline from a regression after a
passing baseline. Report security exposure, controls and residual risk when
the packet contains that evidence. Treat an optional app opportunity as a
proposal and include the proof still needed to qualify it.

Packet integrity, assessment completeness and maintainer authorization are
separate. Historical replay retains the original scope and evidence dates.
Adoption or risk acceptance requires an explicit decision for the verified
exact packet. Workaround retirement requires app-level proof and approval.
PR creation, merge, Renovate cutover and release or delivery each follow their
own approval boundary. Keep raw logs, graphs and receipts in ignored local
evidence or CI artifacts.
