# Compiler provider execution — December 3, 2026

The full automated assessment from main `6f4685f` now observes factory method
execution on Metro's compiler registrar selection path. Descriptor/member
presence and class loading alone receive no execution credit. The adopted
Toolchain 0.14.1, Kotlin/exporter 2.5.0-RC and application declarations stayed
fixed; Metro 1.6.0 was prepared only in the owned candidate copy.

## Observed comparison

| Phase | Create attempts | JVMs | Live OS bindings | Startup-lineage bindings | Recordings |
| --- | ---: | ---: | ---: | ---: | ---: |
| Baseline Metro 1.5.0 | 14 | 9 | 10 | 4 | 54 |
| Candidate Metro 1.6.0 | 14 | 9 | 10 | 4 | 54 |

Both phases recorded
`dev.zacsweers.metro.compiler.compat.k250_dev_10106.CompatContextImpl$Factory`.
Each credited event has the supported factory return descriptor and selector/
registrar caller frames. Counts describe process/phase-scoped execution
attempts, without manufacturing one-to-one compiler-invocation attribution.

The recorded binary name also matches a descriptor and class member in each
phase's independently byte-verified selected Metro compiler artifact. This is
an artifact-name lead, not proof of the defining bytes. Successful return,
initialized context and complete classloader coverage remain unproven. Missing
events establish no unused-provider or retirement conclusion.

Short compiler JVMs can finish between process polls. The profile therefore
records startup PID/time/phase tag and parent process-start events. A child
without an OS sample needs one matching launch from an OS-observed parent,
using the exact reviewed non-setuid host Java executable and a private
argument-file pathname. Its inferred UID basis is explicit. These read-only
bindings authorize no signaling; live resource ownership criteria are unchanged.
The [implementation guide](../release-assessment.md) records limits and
unsupported states. No Java agent, attachment or classpath-content inference
is used.

## Qualification, cost and limits

The run lasted approximately 38 minutes 25 seconds, from 00:14:33 to report
write at 00:52:58 UTC, using 362 of 384 provider requests. Both phases passed
static quality, all 30 contract suites, Android/shared tests, the iOS PullRequest
test plan and both Debug builds. Owned workspaces were removed. Observer
receipts are `observed` with no gaps; raw recordings total 7,594,146 baseline
bytes and 7,601,409 candidate bytes. Raw recordings, decoded inventories and
native logs remain ignored evidence in the existing bundle.

Advisory collection completed 633 queries per phase, each reporting 64 findings:
32 Moderate, 29 High and three Critical. Broader security/provenance remains
incomplete; no safe finding delta, risk acceptance or adoption follows.
Provider evidence retains 58 HTTP 404 responses and four network failures.

The assessment stays **incomplete**. Impact retains
`service_provider_owner_unproven`, `protobuf_generated_owner_unproven`,
`unsupported_source_change_format` and `opaque_runtime_binary_change`.
Unassigned/implicit classpaths, publication-byte coverage and unsupported cache/
classifier surfaces remain provenance gaps. Toolchain/Kotlin catalog coverage
still has unrecognized tags, unreadable release records and a page bound.
Continue those automation gaps; manual new-release assessment remains gated.
Device/exact-OS-floor, restoration, Shared Home UI and signed delivery acceptance
remain separate. No workaround or dependency ceiling was changed.

## Bindings

- Assessment: `bf1e838a4f5da801ef13016b2728cb13`.
- Qualification: `d02a35c13030a519ccad119599bb2414`.
- Packet: `490b64d51cd69a212f51cdeec846c5614a8fa5356466eb0d21af950b07e490a2`.
- Assessment source: `26d03e9923c3ffa6b49394421b7bebfa79f6111edf20a5bacf60a9a5cc2817c2`.
- Baseline observation projection: `8f77200fe86ded27765bae0faf3f8f6998edec846b0fb74a7bc4bcd641e08943`.
- Candidate observation projection: `1d41af2be4f21c749acad509f45f90b2bf100c8c943008b6c2953be8fa3740a2`.

The exact packet verified at 05:57 UTC with no integrity/freshness reasons and
assessment state `incomplete`. This source binding precedes the result note
and checklist updates; it is not an adoption approval for a later source head.
Frozen qualification evidence/check/result receipts were preserved.
