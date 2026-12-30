# Metro selected archives and advisory replay

The replay continued the selected-input work for Metro 1.5.0 → 1.6.1 run
`86c9d80b653c21b6f6e616cd756eb626`. It revalidated the Toolchain 0.14.1
bootstrap checkpoint and replayed the remaining selected archive identities
against publisher receipts from Metro and the sealed Kotlin 2.5.0-RC → 2.5.0
packet `cf89915afec322dec292240087444723`.

| Evidence | Baseline | Candidate |
| --- | ---: | ---: |
| Remaining Gradle-cache archives matched | 24 of 24 | 24 of 24 |
| Remaining Toolchain Maven-cache archives matched | 10 of 10 | 10 of 10 |
| Publisher whole-archive matches | 26 | 26 |
| Publisher checksum matches | 8 | 8 |
| Publisher receipts fresh at the Metro capture | 7 of 34 | 7 of 34 |
| Total selected archive byte identities matched | 277 of 277 | 277 of 277 |

The command reconstructed the 123 shared queries from the bound Toolchain
members. It checked the original OSV batch bodies and response positions,
and verified 11 advisory records. The query batches were captured on
December 27 between 11:45 and 11:47 UTC. Their digests and historical results
verified, and the 24-hour policy refused them as fresh for the December 28
13:12 UTC Metro capture. The 27 older archive receipts also fall outside that
window. The replay leaves the Metro finding delta incomplete.

The coordinator was killed after the two archive checkpoints and before the
shared advisory stage. A missing publisher body and altered OSV body in a
disposable copy were refused. Resume revalidated both archive checkpoints and
recorded the historical advisory result. The original report, patch,
Toolchain checkpoint, and provider ledger remained byte for byte identical.
The ledger stayed at **247 of 384 requests and 160,841,079 of 268,435,456 bytes**,
with zero added requests or bytes. The original deadline also refused further
provider requests.

[Previous Toolchain bootstrap replay](2026-12-28-metro-toolchain-bootstrap-replay.md)

[Fresh publisher and advisory follow-up](2026-12-28-metro-security-refresh.md)
