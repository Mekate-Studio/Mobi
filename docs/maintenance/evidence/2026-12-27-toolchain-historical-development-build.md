# Historical Toolchain development build 0.14.0-dev-4632

Run `784ecee1eb6a1ba9bb47357d802efa38` used the default Toolchain catalog
collector with `assess-releases --toolchain-catalog-only --historical-build
0.14.0-dev-4632`. The disposable checkout was based on
`e9c2a73115854e76ce5221ba56aba06404f6da99` and retained the declared
0.14.1 baseline. The official Maven listing contained the selected version
and the GitHub release listing classified it as Maven-only.

| Evidence | Result |
| --- | --- |
| Official Amper build-info sources JAR | Declares `95a158010b0afe7cda88251a9f1357dbeb731fac` for the exact development version. |
| Official GitHub commit | Resolved the same revision in `JetBrains/kotlin-toolchain`. |
| Publisher archive checksum | Both versioned wrappers and the archive sidecar declare `68d67d92984235fc757a7709110c6c220fc9686f614eb9b3d343aa24608c0c71`. |

This is a source claim backed by an official commit response and a
corroborated publisher checksum declaration. The packet leaves archive-byte
verification, source-to-archive binding and GitHub release eligibility open.

The coordinator was interrupted after persisting the build-info receipt.
Resume rejected a changed ledger, then reused six completed receipts under
the original run ID and deadline after the ledger was restored. The charge
advanced from seven requests and 233,760 bytes to **13 of 384 requests**
and **287,581 of 268,435,456 bytes**. Three signed delivery hops counted
toward the request total.

Packet verification refused a missing or changed sidecar body, expired
receipts, and a changed checksum summary with a recomputed packet digest.
Offline controls also refused missing build-info, a mismatched commit,
a missing publisher sidecar and a checksum disagreement between the
sidecar and wrappers. The restored packet and ledger matched their
original bytes. The packet verified at
`627d8dd89bb5f31df44d83e08ae0524ae7e77c5e67125bb434f0f766959cf944`.

The catalog-only packet retains the wider publication gaps. Raw receipts,
budgets and refusal outputs remain in ignored local evidence.
