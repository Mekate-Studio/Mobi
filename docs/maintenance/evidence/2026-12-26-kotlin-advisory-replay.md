# Paired advisory replay for Kotlin 2.5.0-RC to 2.5.0

Assessment `1508b24b0f3bed4f2b4668d75b1e6e5e` and its paired qualification
`6444371cca673819704fa5d4723be7bf` were replayed in a disposable checkout.
The replay rederived both query sets from the verified native selections and
the source-bound Toolchain distribution attribution. Both classpaths still
verified. The advisory parser reconstructed the same query bindings and
finding records from the retained transport bodies.

| Replayed evidence | Baseline 2.5.0-RC | Candidate 2.5.0 |
| --- | ---: | ---: |
| Advisory queries | 1,042 | 1,042 |
| Queries unique to the phase | 16 | 16 |
| Query batches | 11 | 11 |
| Finding records | 99 | 99 |

There were 1,026 shared queries and 112 distinct verified provider responses
across both phases. The recomputed delta retains all 99 IDs, with zero
introduced or resolved. The candidate's historical blocking set contained 50
High and eight Critical findings. The replay preserved the original risk
decision and provider timestamps.

Controlled copies refused a missing provider receipt despite the inline
response still being present, a receipt stale for the original capture, a
changed response with a valid recomputed body digest, and a changed finding
delta. Each refusal returned an incomplete result. Repeat successful replays
returned identical packets during the proof.

The historical packet had spent **237 of 384** requests. Every replay made
zero additional requests. A separate controlled checkpoint seeded that same
request count and used the production budget client with a local fixture
transport. Across four fresh processes the failure, retry and stale refresh
advanced the count through 238, 239 and 240. A fresh cache hit was free.
Controlled probes used the remaining capacity, and request 385 was refused
before transport. The controlled deadline and byte ceiling stayed fixed.
The historical packet and its acquisition timestamps were preserved.

Raw replay results, refusal controls and the retry ledger stay in ignored
`.maintenance/kotlin-advisory-replay-proof/`. The exercise grants no adoption,
PR or workaround retirement authority.
