# Reuse of build-selected archive receipts

A scoped replay reused four prior JAR receipts against the retained Kotlin
2.5.0-RC and 2.5.0 captures. It then verified all seven remaining archive
references backed by build-selection evidence. Each new JAR matched the
captured SHA-256 and exact length in both phases.

| Pass | Prior JAR receipts reused | JARs verified | Provider requests | Charged bytes |
| --- | ---: | --- | ---: | ---: |
| 1 | 4 | HttpMime, iStack Commons Runtime, Jakarta Activation API, Jakarta XML Bind API | 11 | 257,519 |
| 2 | 8 | JAXB Runtime, Jimfs, JSR-305 | 6 | 1,252,282 |
| Offline check | 11 | All previously matched JARs | 0 | 0 |

All seven newly checked sidecars returned HTTP 404. The first pass reached
its four-download limit and retained the three remaining misses. The second
pass reused the successful downloads and used three fallback slots. The
existing archive, request and byte limits applied throughout. The final
offline check rehashed all eleven retained JARs and reproduced both phases'
matches. Eighteen other outstanding references lack exact-byte build-selection
evidence in these captures and remain open.

- Source assessment `b30077558b47f1e684608d4f25d7e6daf42c76aa82e1f27586ab25fca2addb33`.
- First pass `5a08a3357344cecae212b2289da456d3cf1d3c8a140714e46ab68b4992314f07`.
- Second pass `07955b633533cf07314be3fd02a9944d411f90cff26f6c0eb7f5343ebd0710cf`.
- Offline check `853bd363571163498f065daa9d85bd698a1de3f1d142c3469d95f36c0ee7d00d`.
