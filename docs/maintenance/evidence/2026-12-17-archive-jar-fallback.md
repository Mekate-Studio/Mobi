# Build-selected archive JAR fallback

A scoped replay of the retained Kotlin 2.5.0-RC and 2.5.0 assessment found
eight shared archive claims with exact-byte build-selection evidence among
the 21 recorded sidecar misses. The replay used the first four in capture order.

| Published JAR | Bytes | SHA-256 |
| --- | ---: | --- |
| `FastInfoset-1.2.16.jar` | 317,195 | `056f3a1e144409f21ed16afc26805f58e9a21f3fce1543c42d400719d250c511` |
| `commons-logging-1.2.jar` | 61,829 | `daddea1ea0be0f56978ab3006b8ac92834afeefbd9b7e4e6316fca57df0fa636` |
| `gson-2.11.0.jar` | 298,435 | `57928d6e5a6edeb2abd3770a8f95ba44dce45f3b23b7a9dc2b309c581552a78b` |
| `httpcore-4.4.16.jar` | 327,891 | `6c9b3dd142a09dc468e23ad39aad6f75a0f2b85125104469f026e52a474e464f` |

Both phases matched the same four publisher receipts. The eight requests
charged 1,021,734 bytes, including four 4,096-byte reservations for the
404 sidecars. Seventeen sidecar misses and the eight previously budget-blocked
references remain outside this slice. Overall security remains incomplete.

- Retained packet `b30077558b47f1e684608d4f25d7e6daf42c76aa82e1f27586ab25fca2addb33`.
- Retained native run `1b9c18d36efa9d31a9901ea9d21411a3`.
- Scoped replay `a0dd2d995343d393f4eb2b07fb3d831448b40e1e7e7b34d2429da697f8b94edb`.
