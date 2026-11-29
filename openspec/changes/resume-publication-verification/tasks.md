# Tasks

## 1. Bounded publication progress

- [x] 1.1 Add per-request/aggregate HTTP limits and same-registry artifact verification; pass transport and reference contracts and document costs.
- [x] 1.2 Implement durable paired queue accounting, automatic batches and raw-evidence rederivation; pass interruption, binding, freshness, tamper, lease and quota contracts and document recovery limits.
- [x] 1.3 Integrate the queue with assessment/security and scoped recovery CLI; pass ordering, legacy compatibility and source/resource regression contracts and document the command.

## 2. Evidence and validation

- [x] 2.1 Produce an automated paired progress/resume result beyond the first batch with exact hashes, actual cost and explicit remaining gaps; update the live index/backlog.
- [x] 2.2 Pass all pinned contract suites, static quality and strict OpenSpec validation.

## Workflow follow-up

- Pass the unchanged full native hook and required CI, record receipts on one implementation PR, and leave merge to the maintainer.
- Keep manual new-release assessment gated; completed local assessment and exact-packet human approval still precede one adoption PR.
