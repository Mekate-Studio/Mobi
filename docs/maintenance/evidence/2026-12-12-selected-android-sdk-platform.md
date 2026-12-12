# Selected Android SDK platform publication

Google's stable SDK catalog identified Android 37.0 platform revision 2.
The published archive matched the catalog at 67,281,901 bytes and SHA-1
`ed8ebf7f8822a4de5686d427f237d2fa30ff7410`.
Two HTTPS requests on December 12, 2026 supplied the catalog and archive.
[Google Android SDK catalog](https://dl.google.com/android/repository/repository2-3.xml)

The retained Kotlin `2.5.0-RC` baseline and `2.5.0` candidate both selected
`{sdk}/platforms/android-37.0/android.jar` on the Android classpath. Each
phase's post-build JAR fingerprint and SDK inventory property digest matched
the corresponding member of the publisher ZIP.

| Published member | Bytes | SHA-256 |
| --- | ---: | --- |
| `android.jar` | 43,044,472 | `bf1b4387cc7ca94fc6ef684f040d9d16fbf16248e181819f020736ea2053f177` |
| `source.properties` | 343 | `fa89029fc0cee414cb5e44a37cd3033771217eeecb5086577bb6d9b1b03b5b5f` |

- Retained packet SHA-256 `1b916fd87a570924bbcec56239c201857026331c9967d469f8b7b68a2c64881f`.
- Catalog SHA-256 `c1bd66511b4ecf20181810a5a63801265f17c971798c876a3addd45ac32718d5`.
- Publisher archive SHA-256 `840b23e827f96e64aea4c89a1194aac3dc5f6bad37edb231c5c795d890330e8d`.

The match covers the captured bytes and the corresponding published platform
package. Exact invocation-time reads, other SDK and selected classpath inputs,
and paired security coverage still require evidence. See
[maintenance completion](../maintenance-completion.md).
