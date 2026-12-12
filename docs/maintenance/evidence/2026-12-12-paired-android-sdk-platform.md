# Android SDK platform in the paired Kotlin assessment

The full automated Kotlin run compared fresh native captures for the
`2.5.0-RC` baseline and `2.5.0` candidate. Both phases passed the Android and
iOS checks and completed 630 advisory queries each. The owned workspaces were
cleaned.

The security stage reported `matched` for both phases. Each captured
`android.jar` and `source.properties` matched the corresponding member of
Google's stable Android 37.0 revision 2 archive. The check used two requests and
67,724,265 charged response bytes within the existing assessment budget.
The [standalone evidence](2026-12-12-selected-android-sdk-platform.md) records
the member identities.

The run made 257 provider acquisitions and captured 256,138,784 response bytes.
The packet verified while the assessment remained incomplete. Exact
invocation-time reads and wider selected-input coverage remain open. The
library publication queue reported `publication_total_byte_budget`.

- Assessment run `1cc992c0fe60a086ffb03dd735b5a04e`.
- Native run `4dd5673da72c4df66692f5948f8a84fa`.
- Verified packet SHA-256 `ad6b2ab2f006f0544e49f2610c1edbcfda47baa5a774956e39b34e01481ac522`.
- Frozen source SHA-256 `611664175c03181654a6e843fa57d709b662532b2479ce7c8519ee58859b4b09`.
