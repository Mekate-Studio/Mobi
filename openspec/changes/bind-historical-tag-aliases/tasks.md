# Tasks

## 1. Historical alias inference

- [x] 1.1 Implement source-corroborated historical namespace classification and compact evidence/accounting; pass positive, refusal, annotation, binding and scale controls and document authority limits.
- [x] 1.2 Verify a hash-bound retained-inventory replay with complete accounting and unchanged input, without renewing freshness.

## 2. Automated assessment

- [x] 2.1 Run one fresh full automated assessment from validated history; verify classification outcomes, packet, phase results and cleanup, then retain compact evidence and update the live MNT-01 backlog without altering dated packets.

## 3. Integration validation

- [x] 3.1 Pass all pinned contract suites, static quality and strict OpenSpec validation.

## Workflow follow-up

- Pass the normal full native commit hook, open one implementation PR and wait for required CI; mark it ready after validation. Leave merge, adoption, exceptions and retirement to the maintainer.
- Keep manual new-release assessment gated while the existing automated prerequisite is incomplete.
