# Fresh Kotlin 2.5.0-RC to 2.5.0 assessment

Assessment `c8d84835d4504c317264803eaf0812f9` ended incomplete. It used a
disposable checkout based on `e9c2a73115854e76ce5221ba56aba06404f6da99` with the
assessment implementation and the nine Kotlin declaration files restored to
their RC preimages. The candidate patch reproduced the retained SHA-256
`ff5aabb6847b6570c124ed5955f976c1be5f12bfab48b7feb94fa7f89172033b`.

The focused command rechecked both published releases, their advertised and
resolved commits, and the Maven listings for the Swift exporter, Kotlin/Native
utilities and embeddable compiler. It reused the retained source interval after
the commit identities matched. Upstream, impact and constraint stages completed.

The RC phase passed static quality, maintenance contracts, version and settings
checks, dependency resolution, Android tests and the Android Debug build.
Xcode returned exit 65 in the iOS PullRequest plan. CoreSimulator reported
Mach IPC error -308 while installing or launching the test runner on an owned
iOS 27.1 simulator. The host recorded a `SimLaunchHost.arm64` SIGBUS in the
same failure window. The executor recorded `baseline_failed` and stopped before
the iOS Debug job and candidate phase. Security evidence stayed incomplete
because a passing resolution pair was unavailable.

The assessment coordinator was killed with SIGKILL after native attempt
`20b713d9533f3ecda03cb02cf9275778` wrote its result. `release-assessment-status`
showed `qualification_started` and `resume-release-assessment` reused that
attempt. The provider ledger kept its binding and original deadline and stayed
at **24 of 384 requests** and 9,152,899 charged bytes. Cleanup released the
disposable native workspace. Packet verification passed with assessment state
`incomplete`. A second resume refused the sealed packet.

This establishes resume after a recorded native outcome. A passing pair and
fresh paired security evidence remain open. Local receipts and logs are under
ignored `.maintenance/kotlin-fresh-pair-proof/`. The exercise assessed only the
historical pair and grants no adoption, PR, workaround retirement or cutover
authority.

## Rerun on iOS 27.3

Assessment `76f1611ba3ee58192229d34e35d8100d` used a fresh disposable
checkout with the same source snapshot and candidate patch. Xcode 27.3
(`27C47`) selected an owned iOS 27.3 simulator in each phase. A separate
disposable simulator booted and launched Settings before assessment.

| Check | 2.5.0-RC | 2.5.0 |
| --- | --- | --- |
| Static quality, maintenance contracts and dependency resolution | Passed | Passed |
| Android tests and Debug build | Passed | Passed |
| iOS PullRequest tests and Swift-export checks | Passed | Timed out during the Kotlin framework build |
| iOS Debug build | Passed | Unreached |

The baseline passed native qualification in about 24 minutes. The assessment's
original 45-minute deadline stopped the candidate about 20 minutes into its
phase. The executor recorded `check_timeout` and removed both phase workspaces
and simulators. Paired security evidence was unavailable.

The coordinator retained its original deadline and used **24 of 384 requests**
and 9,152,899 charged bytes. The proof driver allowed it to seal the timeout
without the planned SIGKILL. Packet verification passed with assessment state
`incomplete`. The resume command refused the sealed packet. The earlier
interruption demonstrated reuse of an inconclusive native result. Reuse of a
passing pair still needs a proof. Raw evidence stays in ignored
`.maintenance/kotlin-fresh-pair-proof-27-3/`.

## Phase checkpoint and deadline proof

Assessment `d7fefc05e85779da4fd674e40b7c1901` used the same historical patch
on Xcode 27.3 (`27C47`) and iOS 27.3 (`24C64`). It fixed a 90-minute elapsed
deadline at creation, with an independent 25-minute limit for each native
phase and ten minutes reserved for final evidence. A controlled candidate
timeout first showed that a changed baseline log blocks resume and that
restoring its bytes allows candidate-only qualification.

The RC phase passed Android and iOS tests, both Debug builds and the
Swift-export checks in 24 minutes 35 seconds. The driver sent SIGKILL to the
coordinator after the stable phase started. Resume proved the first attempt
quiescent, removed its candidate workspace, verified the baseline receipt,
and started a new candidate workspace. The stable phase passed the paired
checks in 23 minutes 20 seconds. The second attempt reused the baseline
receipt and has no baseline execution step. Cleanup removed the owned native
workspaces and simulators.

The provider ledger stayed at 24 requests through interruption and recovery.
It then reached **384 of 384 requests**, with 178,131,893 bytes charged against
the original 268,435,456-byte limit and the same absolute deadline. Both
advisory phases recorded 1,042 queries and 99 findings. The partial delta
recorded 99 retained IDs and zero observed introductions or resolutions.
Publication and selected-input attribution gaps kept security incomplete.

Packet verification passed. Summary rendering failed after the native and
provider results had been recorded because it mixed the publication queue
with the maintenance review queue. The renderer was corrected and exercised
against the verified packet offline. The original packet, its operation
status and its provider ledger were preserved. The re-rendered summary and
raw receipts stay under ignored `.maintenance/kotlin-phase-budget-proof/`.
