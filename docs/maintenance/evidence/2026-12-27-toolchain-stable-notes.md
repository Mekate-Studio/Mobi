# Historical Toolchain stable notes and non-versioned tag

The default six-catalog rotation scoped this replay to the six stable
releases with missing notes and one unrecognized tag recorded in the
[official catalog capture](2026-12-27-toolchain-live-catalog.md).
It used controlled catalogs and exact historical JetBrains GitHub requests.
The original official release-page and tag-advertisement digests seal the
historical selection. The adopted Toolchain pin remains 0.14.1.

| Stable release | Release ID | Verified tag commit | Version-specific notes |
| --- | --- | --- | --- |
| 0.1.0 | 334351542 | `4e7b30852d36` | Missing |
| 0.1.1 | 334351530 | `77b204ea7fd4` | Missing |
| 0.1.2 | 334351515 | `6e05d77cb1be` | Missing |
| 0.1.3 | 334351503 | `b21ac80596a5` | Missing |
| 0.1.4 | 334351481 | `9b41409cf5eb` | Missing |
| 0.2.0 | 334351462 | `a389533a0448` | Missing |

Every official release still has an empty body. The six verified source
trees contain no recognized changelog or release-notes document at the
tagged revisions. Exact versioned publisher notes can satisfy this check
when present. Source diffs remain separate evidence. Three comparisons
prove the consecutive intervals 0.1.1 → 0.1.2, 0.1.2 → 0.1.3 and
0.1.3 → 0.1.4. The comparisons for 0.1.0 → 0.1.1 and 0.1.4 → 0.2.0
returned HTTP 404. Their endpoint commits are verified and ancestry remains
unproven in this packet.

The unrecognized tag is
`timofey.solonin/KTC-5549-swiftpm-import-bootstrap-29-07-2026-1785351059`.
Its official ref resolves to `5eaea1a499b7293031270f39767c7a0d38afd2c4`
with subject `Temp`. It had no entry in the retained release listing and
the exact release endpoint returned HTTP 404. The replay accounts for it
as a non-versioned source ref and gives it no release credit.

An injected failure paused the run at the 0.1.1 release request. Resume
refused a changed sealed tag advertisement and preserved the checkpoint
byte for byte. Restoring the fixture let the run reuse its original receipts
and deadline, finishing at **54 of 384 requests** and **3,949,017 of
268,435,456 bytes**, with **32 official HTTPS receipts**. It had charged
23 requests at interruption.

Offline controls accepted an exact versioned notes section and refused
ambiguous headings, a missing release response, a changed release ID, a
moved tag, a missing release-lookup 404, and stale receipts. They spent
zero additional requests. Run `6327243f89618b9209c1d3251de2c208`
verified after restoring the original evidence with packet digest
`9967a9671af254e830907da90411f112a3894d3ff4bdeb1608310a71b546639c`.
The historical assessment remains incomplete because of the missing notes
and two unresolved comparisons. No new release was assessed.
