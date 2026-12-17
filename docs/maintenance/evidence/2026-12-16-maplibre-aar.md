# Selected MapLibre AAR and member bytes

One bounded request to the configured Maven Central endpoint supplied the
published MapLibre Android SDK 13.3.0 AAR. The queue reserved and charged
17,854,054 bytes. The exact archive and its `classes.jar` both matched the
captured SHA-256 and byte count in the Kotlin 2.5.0-RC baseline and 2.5.0
candidate. [Published AAR](https://maven-central.storage-download.googleapis.com/maven2/org/maplibre/gl/android-sdk/13.3.0/android-sdk-13.3.0.aar)

| Input | Bytes | SHA-256 |
| --- | ---: | --- |
| `android-sdk-13.3.0.aar` | 17,854,054 | `9aaf96bc57bdd6ddc06663faf11cc60c7b3b083d0352bb87d50a5771fda615d4` |
| `classes.jar` | 762,366 | `137dec7c3385b12c90855fa63d1b6f494778d8dc9452e74dbe64aca4e1844345` |

Both phase receipts trace their selected inputs to the one publisher receipt.
The result applies to those retained captures. Broader security assessment,
implicit inputs, and invocation-time provenance remain open.

- Retained packet `edc182fb58cd7c5614be32ca3b34a46403e7e50254e2822af6e0b590b47cf49b`.
- Retained native run `fb4eb8e9b65495edfe46b70460d4cbd6`.
- Scoped result `f8845317ac7e187dc6badb7c7d1ee9eff58e45e3093359e3219bc7b2256aad29`.
