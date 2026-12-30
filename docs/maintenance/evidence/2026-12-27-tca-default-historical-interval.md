# Historical TCA and reporting package replay

The default rotation replays the adopted interval from
[the original TCA adoption review](2026-11-14-tca-reporting-assessment.md).
The six catalogs use controlled inputs. Historical release and source
requests use the three official Point-Free repositories.

| Package | Baseline Xcode pin | Candidate Xcode pin | Official source interval |
| --- | --- | --- | --- |
| Composable Architecture | 1.26.0 | 1.26.2 | 15 commits and 14 changed paths |
| XCTest Dynamic Overlay | 1.10.0 | 1.13.1 | 35 commits and 69 changed paths |
| Issue Reporting | Absent | 2.1.2 | 18 commits and 53 changed paths from the shared 1.10.0 ancestor |

The baseline and candidate Xcode workspace states match all 15 and 16 pins
in their committed locks, respectively. The 13 other pins match exactly.
The direct TCA declaration changes to 1.26.2 in both
`ios-app/Dependencies/Package.swift` and the Xcode project. The only other
package changes are the overlay revision update and the new Issue Reporting
pin. The canonical Issue Reporting repository published 1.10.0 at the same
source revision as the baseline legacy overlay tag and Xcode pin.

Offline SwiftPM manifest dumps with Xcode 27.3 selected `Package.swift` for
all five installed phase/package combinations. The baseline uses Swift tools
6.1 for TCA and 6.0 for the overlay. The candidate uses 6.4 for TCA and the
overlay and 6.0 for Issue Reporting. The selected candidate TCA manifest
uses the canonical reporting products. The overlay manifest keeps its
compatibility products and forwards them through underscored targets to
those canonical products. The replay ties the raw manifests, including
compiler-specific alternatives, to the verified source trees at the official
tag revisions.

The provider was interrupted on the TCA 1.26.2 release request. The default
CLI checkpoint recorded 35 of 384 attempts. Resume refused a changed sealed
fixture containing a modified candidate lock and preserved the checkpoint
byte for byte. Restoring the fixture let the same run reuse its existing
receipts and finish at **58 of 384 attempts** and **1,437,410 of
268,435,456 bytes**, with **39 official HTTPS receipts**. The run ID,
deadline and receipt prefix stayed the same.

Offline packet checks refused a missing publication response, stale
responses, a moved overlay tag and a changed Issue Reporting manifest blob.
The local verifier also refused a changed workspace revision, an incorrect
manifest selection and a changed reporting product owner. Restoring the
original evidence verified the packet again. These checks spent zero
additional requests.

Run `d3850f47ad2165bfd39d7c50e422d22c` sealed packet
`c7ae40475ca04e54d6ad252e789bf85ba3d1161da6a78f01dd156ad48357d788`.
The original Xcode resolution and native qualification remain historical
evidence. This run refreshed official release and source evidence and
replayed manifest selection. It did not launch fresh native app tests.
