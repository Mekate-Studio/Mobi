# Controlled Swift resolution and assessment resume

Xcode 27.3 resolved Mobi's `app` scheme on a disposable checkout of
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The control used all 16 committed
package revisions from local Git mirrors and the cached, checksum-verified
MapLibre archive. The candidate changed only Swift Clocks. Its local
`1.1.999999` tag added one Swift API marker to the committed 1.1.1 revision.
The tag and the catalog/interval responses existed solely for this rehearsal.

The baseline Xcode resolution reproduced the committed manifest and lock
byte for byte. The candidate Xcode resolution changed the manifest's exact
Clocks requirement and the lock's Clocks version, revision and origin hash.
The other 15 pins kept their original values. Assessment preparation matched
both resolver-checkout files byte for byte before passing them to the
executor.

The scoped native check resolved the actual Xcode project again in each
phase with its exact lock. It built the checked-out Clocks package and ran a
native macOS consumer that verified clock advancement. It also compiled and
linked that consumer for arm64 iOS Simulator with a 26.0 deployment target.
The candidate consumer referenced the marker, and the check verified the
selected package checkout against the requested revision. The iOS simulator
binary was inspected for its platform and deployment target. Full Mobi app
builds, simulator execution, Android and release security assessment are
outside this controlled proof.

Assessment `5625fcf88f7277eb07d47110ca56d044` was interrupted after its
baseline passed and the candidate check started. The runner refused a
deliberately altered retained lock and preserved the interrupted report and
provider ledger byte for byte. Restoring the lock let the same assessment
resume with the same patch digest and deadline. It cleaned the interrupted
native workspace and both phases passed on the second attempt. The provider
ledger remained at **5 of 384** controlled acquisitions with zero live
release-provider calls. The packet verifier checked the patch, lock,
checkpoint and native result. The assessment retained an incomplete
decision because the rehearsal supplied no release security evidence.

The input, first-attempt status, transport trace, Xcode-generated diff,
native logs and sealed packet are retained under ignored
`.maintenance/swift-resume-proof/`. The rehearsal uses the actual
`ReleaseAssessment`, resolver-lock verification, native executor, recovery
and packet verifier with a local catalog transport and a scoped Swift check.
The local transport exercises the normal provider request ledger without
contacting release providers. The controlled candidate carries no adoption
authority.
