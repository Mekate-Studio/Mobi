# Metro ownership and advisories in assess-releases

The historical Metro 1.5.0 → 1.6.1 assessment reused the sealed passing
Android Debug build and tests and iOS simulator Debug build and tests for
both phases on Kotlin 2.5.0. It verified the same app inputs and candidate
patch in a disposable checkout. The candidate patch SHA-256 was
`083acbb6420b207b417ccddf6bd38b4481d9d74718d895f86c4e5c3d39cc1fc3`.

| Evidence | Baseline | Candidate |
| --- | ---: | ---: |
| Selected archives | 277/277 | 277/277 |
| Explicit classpath paths | 279/279 | 279/279 |
| Verified JVM and native compiler spans | 12 JVM, 8 native | 12 JVM, 8 native |
| Embedded containers and member claims | 6 containers, 35 claims | 6 containers, 35 claims |
| Verified embedded class matches | 10,338 | 10,338 |
| OSV queries | 1,042 | 1,042 |

The coordinator was killed after the native evidence checkpoint. The first
resume recorded a controlled HTTP 503 for the exact Metro runtime query
and paused. Substituting the earlier sealed zero-request ledger was
refused. With the current ledger restored, the second resume retried that
query against OSV and reused receipts for the other 1,046 distinct queries.
The run kept its deadline and charged **2 of 384 requests and 8,388,624 of
268,435,456 bytes**, including the reservation for the failed attempt.
Offline verification reproduced the packet and refused a byte change in
the recorded OSV response.

The completed packet reproduced 99 retained, zero introduced and zero
resolved advisory IDs. The candidate still had 50 High and eight Critical
findings under the blocking severity policy. MNT-02 and MNT-03 are
complete for this pair. The source-impact stage remains incomplete, the
optional Metro publisher attestation remains open, and risk decisions
remain with the human reviewer.

Run `bbf66f2f77f4e0d2a59629fb07919a0c` recorded packet SHA-256
`bd8b000a8d46a2de4318b8a90b07d2e53fbc58a4e7405d0028c6baecd1423635`.
The qualification logs, provider bodies and interruption controls live in
ignored local evidence.

[Owner-based Metro advisory replay](2026-12-28-metro-owner-advisories.md)
