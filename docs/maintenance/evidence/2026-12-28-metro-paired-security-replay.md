# Metro paired selected-input and security replay

The replay used the sealed Metro 1.5.0 → 1.6.1 live assessment, which
qualified the exact five-file patch in paired Android and iOS checks
before its provider ledger reached 384 requests.
[Original live assessment](2026-12-28-live-metro-161-rotation.md)

## Offline request proof

The verifier checked the original provider bodies, both advisory receipts,
and the phase specifications of the sealed publication queue. The original
packet and ledger were read-only throughout the replay.

| Evidence | Offline result |
| --- | ---: |
| Publication groups if planned separately by phase | 400 |
| Publication groups in the shared queue | 202 |
| Groups satisfied by fresh matching publisher receipts | 149 |
| Groups awaiting further verification | 53 |
| Exact OSV requests replayed | 100 |
| Exact Metro attestation 404s reused | 10 |
| Provider requests issued by the replay | 0 |

The queue verified 36 retained sidecars and 113 retained artifacts. Matching a
publisher response uses the exact selected archive or AAR member identity
for every phase that presents it. The advisory replay reproduced all 919
queries per phase and the recorded advisory results. There were 914 shared
queries and five unique to each phase. The retained response and absence
checks refused expired observations, altered response bytes and an altered
HTTP status.

## Fresh paired rerun

The disposable checkout prepared the same five-file patch, with SHA-256
`083acbb6420b207b417ccddf6bd38b4481d9d74718d895f86c4e5c3d39cc1fc3`.
Baseline Android and iOS tests and debug builds passed. The coordinator was
interrupted at the durable baseline checkpoint. Resume kept the same run ID,
deadline and ledger at six charged requests and reused the baseline receipt
when it started the candidate phase. Candidate Android and iOS tests and
debug builds passed, and the checkout diff matched its starting state after
cleanup.

| Evidence | Original packet | Fresh paired rerun |
| --- | ---: | ---: |
| Charged provider requests | 384 | 247 |
| Charged bytes | 222,124,296 | 160,841,079 |
| Charged requests in the publication queue | 172 | 60 |
| Publication groups processed | 151 of 202 | 202 of 202 |
| Selected archives verified per phase | 17 of 277 | 86 of 277 |
| Swift source pins verified per phase | 0 of 16 | 16 of 16 |
| OSV queries completed per phase | 919 | 919 |

The packet verifier accepted run `86c9d80b653c21b6f6e616cd756eb626` with
seal `ef11cb141ca4f395a10f76c3323e33a384ce514b5239dfabca5c1730b42aea9f`.
The shared queue cut its charged requests by 112. The full rerun used 137
fewer requests and 153.39 MiB of the 256 MiB budget. It reused 100 OSV
responses as exact matches for the current queries. Both phases returned the
same 89 advisory records with no phase-only advisory IDs.

MNT-02 and MNT-03 remain incomplete. The 191 selected archives still unverified
in each phase include 149 Toolchain bootstrap paths, 24 Gradle cache paths and
18 paths under the library caches. Classpath and embedded-content ownership
also remain open. The query comparison is complete, with the finding delta
still gated on provenance. Metro publisher attestation remains open under the
optional policy. The report retains the separate source-impact gaps and gives
no adoption or PR authorization.
