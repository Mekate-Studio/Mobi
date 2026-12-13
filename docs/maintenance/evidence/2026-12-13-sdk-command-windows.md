# Android SDK compiler command windows

An isolated Android run at source `a457076` used the adopted Toolchain
0.14.1 and Kotlin 2.5.0-RC with the new assessment observer. All 94 Android and
shared tests and the Android Debug build passed. No candidate was built in
this focused run.

| Android validation command | Matching endpoint fingerprints | SDK-selected Kotlin spans enclosed |
| --- | ---: | ---: |
| Android and shared tests | 2 | 11 |
| Android Debug build | 2 | 0 |

All four samples and the post-build fingerprint matched the 43,044,472-byte
platform JAR with SHA-256
`bf1b4387cc7ca94fc6ef684f040d9d16fbf16248e181819f020736ea2053f177`.
The Debug build produced no additional selected Kotlin spans in this capture.
Each observed compiler span was assigned to one command window.

An offline reporting replay used the new Android capture, a retained peer
capture, and the two sealed publisher bodies. The new capture reported one
publisher match and 11 enclosed spans. The retained peer had no window
observations. The replay made zero provider network requests and retained the
exact invocation-time byte gap.

- Adopted compiler capture file SHA-256 `b52f693f1922df212317ea4ca18e9a0c35ed21b325fa9439ed5dfa650dd00175`.
- Retained publisher packet `903f0f777017ef2cf821afa03b63d163d70b40c7871ad2389a8138c2daaf77c5`.
