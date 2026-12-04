# Design

## Context

See proposal.md. The retained RC2 command was marked failed because a 3,032-byte regex match connected COMPILE scope to an error-prone artifact path. Its actual failure was a missing Gradle cache path. The HTTP client also sends GitHub's vendor Accept header to YouTrack, which documents standard JSON.

## Goals / Non-Goals

Correct evidence acquisition and interpretation without relaxing semantic failures, qualification, freshness or human decisions. Do not repair dependency candidates, investigate new releases manually, waive missing evidence or modify historical packets.

## Decisions

- Select response media by exact allowed host: GitHub API vendor JSON, YouTrack/OSV standard JSON, raw artifact/document hosts `*/*`. Preserve existing POST Content-Type and GitHub-only authorization through stdin. Record the requested Accept type in success/failure receipts. A second-media retry would hide the original protocol failure and increase cost, so none is added.
- Replace the free-text `compile.*error` heuristic with explicit compiler diagnostic forms, retaining the existing Compilation failed, Kotlin/Swift/test, network, prerequisite and unsupported-target behavior. Avoid a special allowlist for one cache path: the defect is false positive inventory matching, and unexplained nonzero exits already belong to infrastructure.
- Retain command classification beside its exit/time/log hash so reviewers can trace the decision. Logs remain evidence rather than proof of dependency causality; unknown syntax stays inconclusive.
- Verify the original retained command hash before replay. Publish only compact classification results, without rewriting the old packet or treating the replay as fresh native evidence.
- Continue from the existing bound history snapshot, validated by the normal history policy. This preserves candidate rotation across the new task checkout; it transfers no qualification or risk grant. Run one fresh full automated assessment and the normal local/hosted gates.

## Risks / Trade-offs

- Unsupported compiler wording can remain inconclusive → explicit supported diagnostics are covered by controls; no broad lexical inference.
- Public provider access can still fail after correct negotiation → retain HTTP failures and the incomplete gate without forwarding credentials.
- Fresh qualification can fail for unrelated reasons → preserve phase attribution and cleanup; do not relabel old results or relax guards.

## Migration Plan

Pass focused contracts and the digest-bound replay, then freeze source for full local automation. Verify the resulting packet before compact result-note edits; pass all pinned suites, static/OpenSpec validation, the unchanged native commit hook and required CI in one implementation PR. Revert that PR for rollback. Human merge, adoption, exceptions and retirement remain separate.
