# Historical Concurrency Extras 1.3.2 to 1.4.3 in the default assessment

The six-catalog rotation reused the historical Swift verifier from the
[Clocks replay](2026-12-27-clocks-default-historical-interval.md). It
bound both official Concurrency Extras releases, their exact Git tags,
commits and endpoint trees. GitHub reported a linear interval with
**20 commits**, and the verified trees identified **20 changed paths**.
[Official source comparison](https://github.com/pointfreeco/swift-concurrency-extras/compare/5a3825302b1a0d744183200915a47b508c828e6f...8a4260f7373493435bd21194585c95b72bfdd401)

| Phase | Concurrency Extras release | Resolved Git revision | Selected package manifest |
| --- | --- | --- | --- |
| Baseline | [1.3.2](https://github.com/pointfreeco/swift-concurrency-extras/releases/tag/1.3.2) | `5a3825302b1a0d744183200915a47b508c828e6f` | `Package@swift-6.0.swift` |
| Candidate | [1.4.3](https://github.com/pointfreeco/swift-concurrency-extras/releases/tag/1.4.3) | `8a4260f7373493435bd21194585c95b72bfdd401` | `Package.swift` |

Both retained Xcode locks matched the historical Mobi commits byte-for-byte.
The verifier matched all 16 remote pins in each retained Xcode workspace state
to its lock. Concurrency Extras was the only pin that changed. The Mobi
package manifest changed only that exact dependency declaration. The baseline
workspace comes from the earlier TCA rehearsal and matches both the
Concurrency Extras baseline lock and the Mobi package manifest.

The retained upstream manifest files matched every root package manifest
in the corresponding official Git tree. Both selected files declare Swift
tools 6.0. An offline SwiftPM manifest dump using the installed Xcode 27.3
confirmed the selected filename at each endpoint through its compiler trace.
That replay reproduced the selection described in the original review with
Xcode 27.2. The historical Xcode locks and workspace states remained the
resolution evidence. [Original Concurrency Extras qualification](2026-11-15-concurrency-extras-assessment.md)

A controlled transient failure paused the candidate release lookup at
**25 requests and 317,766 charged bytes**. Resume refused a changed copy
of the retained candidate lock. After restoration, the same run reused
its completed receipts and finished at **32 of 384 requests** and
**368,935 of 268,435,456 bytes**, under the original deadline. The final
ledger contains 13 successful official GitHub receipts.

Offline controls refused a moved tag, changed manifest bytes, a wrong
selected manifest despite the matching tools version, a wrong workspace
revision, and stale receipts. The restored packet
`6277132658e67547a26ff5c8e1536f9c` verified. The shared verifier also
reverified the earlier Clocks packet.
