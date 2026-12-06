# Design

## Context

See proposal.md. The existing packet already has catalog, candidate-stage and security evidence. Its decision function and verifier are authority boundaries. The generic assessment-to-adoption command is not implemented, although scoped Toolchain risk/adoption machinery exists separately.

## Goals / Non-Goals

Provide a finite completion view using those existing inputs. Do not repair provenance, reinterpret upstream releases, change candidate eligibility, invent approval receipts or turn app-maintenance debt into assessment requirements.

## Decisions

- Use four stable milestone IDs matching the agreed completion areas; keep supporting impact/constraints/qualification/cleanup/evidence states separate. A percentage based on input counts would misrepresent the remaining scope.
- Classify known security gaps explicitly and retain every unknown as an unmapped blocker. Security completion continues to require the existing whole-stage result, both advisory phases and comparison; provenance cannot be inferred from query success.
- Include catalog and candidate evidence paths, exact source/policy/run identity and complete gap lists in JSON, with compact counts/paths in the existing summary. No new schedule, CLI or provider collection is needed.
- Keep the matrix informational and the generic handoff explicitly not implemented. Existing decision/gate behavior remains unchanged. Add it before sealing the packet; older packets are not rewritten.

## Risks / Trade-offs

- A green subset mistaken for overall readiness → explicit separate states, missing-evidence controls and no authority/percentage fields.
- A new gap silently omitted → explicit known lists plus unmapped blocker controls.
- Retained replay mistaken for fresh assessment → report hash and source binding, no providers/native rerun or freshness claim; normal local/hosted integration validation still applies.

## Migration Plan

Add pure reporting and integration contracts, replay the preceding retained automated packet without mutation, and update the live completion matrix/backlog. Pass all existing suites/static/OpenSpec, normal native hook and hosted CI in one implementation PR. Revert that PR for rollback. Leave archive, adoption and merge to the maintainer.
