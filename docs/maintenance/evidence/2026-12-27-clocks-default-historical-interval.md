# Historical Clocks 1.0.6 to 1.1.1 in the default assessment

The six-catalog rotation bound the two official Clocks releases, their exact
tags and commits, and the complete endpoint tree delta. GitHub reported a
linear interval with **10 commits**. The verified trees identified **16 changed
paths**. The exact historical requests were authenticated and charged to the
same provider ledger as the controlled catalog inputs.
[Clocks source comparison](https://github.com/pointfreeco/swift-clocks/compare/cc46202b53476d64e824e0b6612da09d84ffde8e...82440fa0a8b1c381a6d1e8e0fc7bbba53ec63204)

| Phase | Clocks release | Resolved Git revision | Selected package manifest |
| --- | --- | --- | --- |
| Baseline | [1.0.6](https://github.com/pointfreeco/swift-clocks/releases/tag/1.0.6) | `cc46202b53476d64e824e0b6612da09d84ffde8e` | `Package@swift-6.0.swift`, tools 6.0 |
| Candidate | [1.1.1](https://github.com/pointfreeco/swift-clocks/releases/tag/1.1.1) | `82440fa0a8b1c381a6d1e8e0fc7bbba53ec63204` | `Package.swift`, tools 6.4 |

Both retained Xcode `Package.resolved` files matched their historical Mobi Git
blobs byte-for-byte, before and after the Clocks adoption. The retained
resolution observations reported success and the expected Clocks release in
each phase. The Clocks revision matched the corresponding official tag in
both locks, the other **15 pins** matched across the pair, and the Mobi package
manifest changed only the exact Clocks version. Both upstream package manifest
variants at each endpoint matched the bytes in the retained mirror and the
blob identities in the corresponding official Git tree. The retained
manifest dumps identify the selected tools profiles in the table.
[Original Clocks qualification](2026-11-15-clocks-assessment.md)

A controlled transient failure paused the candidate release lookup at
**25 requests and 318,946 charged bytes**. Resume refused a changed copy of the
retained candidate lock before writing the packet or ledger. Restoring it
allowed the same run to reuse its completed official receipts and finish
at **33 of 384 requests** and **375,110 of 268,435,456 bytes**. The final
ledger contains 14 successful official read-only GitHub receipts and the
same deadline as the paused run.

Offline verification refused a moved candidate tag, an altered upstream
manifest, a changed retained lock and expired provider receipts. The restored
packet `76796e2bf30e951d33e53f657e05fd5d` verified. The completed evidence
covers the historical release, source interval and retained Xcode inputs.
Native qualification is captured in the original adoption review.
