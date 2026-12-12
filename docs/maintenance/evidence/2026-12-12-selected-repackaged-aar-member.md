# Selected AAR member publication evidence

The compiler library verifier matched AndroidX Emoji2 1.4.0's selected
`libs/repackaged.jar` and `classes.jar` against their exact names in the
published AAR. One fresh Google Maven request supplied the 143,546-byte
AAR, with SHA-256 `433febd3434a45667176c76a64f3f205ca6335a6b544c5b5d57f25a38a375242`. The match used the retained selected
inputs from both phases of the previous Kotlin packet. [Google Maven AAR](https://dl.google.com/dl/android/maven2/androidx/emoji2/emoji2/1.4.0/emoji2-1.4.0.aar)

| Member | Bytes | SHA-256 |
| --- | ---: | --- |
| `classes.jar` | 87,294 | `3754ea9040ac7b657cf61a91ca707f6b90122f5ffac54bb871fcdc3234605652` |
| `libs/repackaged.jar` | 68,235 | `de10d78b35a33c1ade2607b63c29b3b70a856cad821b5bc711a9018eed9a43ab` |

The prior Kotlin packet identified the repackaged member as unsupported.
An offline replay matched it using the retained AAR, and the fresh request
reproduced both member matches in both retained phases. Contracts cover
shared acquisition, exact member names, missing and changed bytes, and unsafe
ZIP entries. The scoped result grants publication byte correspondence for the
two selected members. [Previous Kotlin assessment](2026-12-12-kotlin-published-release-scope.md)

Fresh paired Kotlin qualification remains incomplete. The first run stopped
on a timing-sensitive Gradle shutdown contract. A retry passed the baseline
and candidate Android checks and reached the assessment deadline during
candidate iOS. Its packet verified with an incomplete outcome. A third run was
interrupted during candidate iOS. The original security and broader provenance
requirements remain open. [Maintenance completion](../maintenance-completion.md)

- Retained capture packet `1b916fd87a570924bbcec56239c201857026331c9967d469f8b7b68a2c64881f`.
- Verified incomplete retry packet `c484ab41cb067fc72a67fd8df8772140e3c42da8637cbb729a5ef5b861e075ac`.
- Source base `39e8d4ecb7886a2b110ebd0ea381f781a8566788`.
