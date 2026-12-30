# Metro Toolchain bootstrap replay

The replay used the sealed Metro 1.5.0 → 1.6.1 packet and its two passing
Android and iOS captures from run `86c9d80b653c21b6f6e616cd756eb626`.
It checked the source-bound Toolchain 0.14.1 attribution against the selected
member paths, sizes and SHA-256 values in each capture. The retained
attribution was bound to the reviewed distribution by the repository's
[Toolchain dependency receipt](2026-11-21-toolchain-0141-dependencies.json).

| Evidence | Baseline | Candidate |
| --- | ---: | ---: |
| Previously unverified bootstrap archives matched | 149 of 149 | 149 of 149 |
| Selected bootstrap paths matched | 350 | 350 |
| Unique selected bootstrap byte identities matched | 216 | 216 |
| Other selected archives with the same bytes | 8 | 8 |
| Selected archives verified before replay | 86 of 277 | 86 of 277 |
| Selected archives verified after replay | 243 of 277 | 243 of 277 |
| Additional advisory queries identified | 123 | 123 |

The eight other selected archives per phase are copies under the extracted
Gradle distribution. The replay matched their bytes to the reviewed
Toolchain members. Gradle publisher and classpath ownership remain open.
The 34 remaining selected archives per phase comprise 24 Gradle cache paths
and 10 library cache paths. These and the classpath and embedded-content
ownership gaps keep MNT-02 open. The 123 additional advisory queries are
identical across phases and remain unqueried in this packet. The finding
delta and MNT-03 remain incomplete.

The coordinator was killed after the baseline checkpoint. Missing attribution,
altered attribution bytes and a modified checkpoint with a recomputed digest
were refused. Restoring the original evidence let the command revalidate the
baseline receipt and finish the candidate. A repeat invocation verified both
receipts. The supplement uses the original run ID, deadline, exact Metro patch
and source captures. The sealed report and provider ledger remained byte for
byte identical. The transport was blocked during rehearsal, and the ledger
stayed at **247 of 384 requests and 160,841,079 of 268,435,456 bytes**.

[Original paired Metro replay](2026-12-28-metro-paired-security-replay.md)
