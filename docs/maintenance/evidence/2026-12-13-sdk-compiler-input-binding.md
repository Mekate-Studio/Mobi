# Android SDK publisher proof in the compiler input report

The paired Kotlin replay joined the published Android 37.0 revision 2 JAR
to the exact selected SDK path in each phase. It checked the bound phase
capture, SHA-256 and length against the publisher archive member. The raw
catalog, archive and native evidence were verified against the retained
packet before reuse.

| Phase | Selected SDK publisher matches | Maven input matches |
| --- | ---: | ---: |
| Baseline | 1 | 223 |
| Candidate | 1 | 223 |

Both captured JARs were 43,044,472 bytes with SHA-256
`bf1b4387cc7ca94fc6ef684f040d9d16fbf16248e181819f020736ea2053f177`.
The two compiler captures have distinct digests. The replay refused a phase
swap despite the shared JAR identity and made zero network requests.

The compiler report treats this match as Android SDK publisher evidence.
Exact invocation-time reads, other selected inputs and paired security coverage
still require evidence. See [the paired archive proof](2026-12-12-paired-android-sdk-platform.md).

- Retained packet `903f0f777017ef2cf821afa03b63d163d70b40c7871ad2389a8138c2daaf77c5`.
- Retained native run `c44fc8dbca5b38d4c55443c286e28fb6`.
