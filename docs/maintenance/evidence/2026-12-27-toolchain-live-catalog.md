# Fresh Toolchain catalog coverage

Run `ce7847c276aa2e57473455501e4afdf1` used the default assessment's
Toolchain catalog collector with `assess-releases --toolchain-catalog-only`.
The disposable checkout used the declared 0.14.1 pin and was based on
`e9c2a73115854e76ce5221ba56aba06404f6da99`. It read the official GitHub
release listing, Git tag advertisement and JetBrains Maven listing. The
version-specific requests checked the adopted 0.14.1 release and the
commit resolved from its tag.

| Channel | GitHub release records | With release notes and matching tags | Maven versions | Maven-only versions |
| --- | ---: | ---: | ---: | ---: |
| Stable | 29 | 23 | 9 | 0 |
| Prerelease | 0 | 0 | 787 | 787 |

The bounded GitHub and Maven listings both completed. All 29 stable GitHub
records had an exact advertised tag. Six lacked release notes. The Git
advertisement also contained one tag outside the recognized version names.
The adopted stable record matched release ID `451706225`, the pinned release
digest and commit `f53674bce744f0b5e9ff235110dcc1d565d2c114`.

The official Maven listing accounted for the prerelease channel as development
versions. All 787 lacked a corresponding GitHub release in the captured
listing. The collector withheld release credit, including for the 102
Maven-only prereleases above the declared pin. The
[historical upstream rotation](2026-12-27-toolchain-default-upstream-rotation.md)
records the positive published-prerelease behavior under controlled inputs.

The coordinator was interrupted after persisting the GitHub release page.
Resume rejected a changed ledger, then reused the original receipt under
the same run ID and deadline after the ledger was restored. The charge
advanced from one request and 184,895 bytes to **five of 384 requests**
and **231,835 of 268,435,456 bytes**. Verification refused altered response
bytes, expired receipts and a fabricated prerelease count with a recomputed
packet digest. The restored packet verified at
`d1767f5ce8077ea7ecad1ce7d2a3de6521b6c981ee2b928a2b575857ff128c10`.

The catalog-only packet records the publication gaps and leaves the broader
MNT-01 prerequisite open. Raw receipts and refusal outputs are retained in
ignored local evidence.
