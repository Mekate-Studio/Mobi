## 1. Selected-byte interpretation

- [x] 1.1 Implement bounded scope-preserving artifact/plugin bindings; verify exact/ambiguous/opaque/missing/conflicting/overflow cases with focused contracts.
- [x] 1.2 Integrate capture and security query origins without relaxing broader gates; verify capture and security regression contracts and document authority/limits in the guide.

## 2. Automated evidence and integration

- [x] 2.1 Replay both retained phase producers automatically with input/output hashes and cost; publish a compact coverage record and update the backlog while keeping raw evidence ignored.
- [x] 2.2 Pass the pinned full contract dispatcher, static checks and strict OpenSpec validation.

## Workflow follow-up

- Review the implementation PR and leave merging to the maintainer.
- Require the normal native hook and hosted checks; record their results on the implementation PR.
- Keep manual new-release assessments gated until the whole automation prerequisite is operational.
