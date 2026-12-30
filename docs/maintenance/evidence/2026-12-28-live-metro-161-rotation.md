# Live Metro 1.5.0 to 1.6.1 assessment

The default six-catalog rotation selected Metro 1.6.1 on the disposable
Mobi checkout of `e9c2a73115854e76ce5221ba56aba06404f6da99`. The current
Kotlin pin was 2.5.0. The official compatibility table admits Metro 1.6.0
and later for that exact Kotlin version.

The official publications and advertised tags bound the interval from
`ef9ddf2a5e16456bfbc4803cd87727b6cd9fad27` to
`81f286fa1aa9191b1c15c8adfa61a3387d271acd`. A bounded Git endpoint diff
covered all 1,687 changed paths after the compare API reached its file limit
and omitted required endpoint content. The continuation replayed the sealed
interval. It verified Maven metadata and bytes for the compiler, common
runtime, JVM runtime and both Apple ARM64 runtimes at both endpoints.
[Publisher comparison](https://github.com/ZacSweers/metro/compare/ef9ddf2a5e16456bfbc4803cd87727b6cd9fad27...81f286fa1aa9191b1c15c8adfa61a3387d271acd)

The first packet stopped before patch preparation on an unclassified tag.
The continuation checked the exact Metro and Toolchain refs against the
complete publisher release catalogs and proved their advertised commits.
Their source-only classification resolved the catalog gaps. The original
packet stayed sealed. The second disposable checkout changed only assessment
code and kept the selected publication, run ID and deadline. It inherited the
first packet's 62 provider requests, byte charges and receipts.

The candidate patch changed the Metro compiler and runtime declarations in
five module manifests. Applying the generated diff in a scratch directory
reproduced the exact prepared postimage hashes. The assessment interrupted
after the passing baseline receipt and before candidate startup. Resume
reused that receipt and ran only the candidate native phase.

| Phase | Android tests and debug build | iOS simulator tests and debug build |
| --- | --- | --- |
| Metro 1.5.0 baseline | Passed | Passed |
| Metro 1.6.1 candidate | Passed | Passed |

The provider ledger held 94 requests at interruption. Resume reused all 77
successful upstream receipts and charged the ten repeated optional
publisher-attestation lookups to the same ledger. Those lookups returned
HTTP 404 and the publisher attestation claim remained open.

The compiler JAR, Android JVM runtime JAR and iOS simulator ARM64 runtime
KLIB selected by the native checks matched the publisher archive hashes
in both phases. The check covered 10 Android compiler invocations and
four iOS simulator compiler invocations per phase. Cleanup completed.
Offline verification refused an altered patch and a substituted
candidate. The restored packet verified.

The completed run charged **384 of 384 provider requests** and
**222,124,296 of 268,435,456 bytes**. The request limit stopped further
selected-input and security acquisitions. MNT-01 is complete in this
packet. The assessment remains incomplete for source-impact and security
evidence, including selected-input attribution.

Run `ec89acb9dca035343421cd4223b35d25` sealed packet
`3d959d527a2c94dda31bd307af5b928a03e2e1f7efd71ac3d3cbcf7a783e3c9e`
and patch
`083acbb6420b207b417ccddf6bd38b4481d9d74718d895f86c4e5c3d39cc1fc3`.
