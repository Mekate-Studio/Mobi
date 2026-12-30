# Prioritized Kotlin publication and selected-input verification

Assessment `27c2bf50bb312ef95855475ee0198c25` qualified Kotlin 2.5.0-RC and
2.5.0 in a disposable checkout. Both native phases passed on iOS 27.3. The
candidate patch retained SHA-256
`ff5aabb6847b6570c124ed5955f976c1be5f12bfab48b7feb94fa7f89172033b`.
The run used **294 of 384 requests** and 251,975,228 of 268,435,456 bytes.

The named prior packet supplied 74 fresh checksum responses and 128 fresh
artifact responses. The queue checked their bodies and observed identities
while preserving the source timestamps. Fresh exact compiler JAR downloads
used 16 range requests and 118,392,919 bytes from the same ledger. The two
matched JARs cover the observed JVM compiler and Swift exporter classpaths.

| Evidence | Prior replay | Prioritized replay |
| --- | ---: | ---: |
| Publication queue entries processed | 204 of 212 | 212 of 212 |
| Selected archives verified per phase | 231 of 277 | 276 of 277 |
| Explicit compiler inputs verified per phase | 270 of 279 | 279 of 279 |
| Provider requests used | 384 | 294 |

Paired compiler classpath closure passed, including implicit inputs. Swift
exporter compile and runtime publisher checks matched in both phases. Each
Android app JAR classpath matched all 37 selected bindings, and embedded
publisher attribution matched all six selected archives per phase. Both OSV
query sets completed with 1,042 queries and 99 shared advisories. The overall
finding delta remains incomplete while selected archive ownership is open.

The remaining selected archive is the shared Gradle-side
`org.jetbrains.kotlin:kotlin-compiler-embeddable:2.2.10` JAR. Its SHA-256
sidecar returned 404. Fetching the complete 56,259,401-byte JAR would have
exceeded the 16,460,228 bytes remaining in the ledger. The older publisher
range receipts for that JAR were outside the 24-hour freshness limit.
Broader metadata and archive-reference gaps also remain.

The standalone verifier initially omitted the range transport dependency.
After correcting that import, it verified the same sealed packet offline.
Controlled copies refused a modified chunk and stale range evidence with
zero additional provider requests. The packet and raw evidence stay in
ignored `.maintenance/kotlin-security-priority-proof/`. The exercise grants
no adoption, risk acceptance, PR, or Renovate cutover authority.

## Gradle compiler closure

Assessment `a7ff8532ca3f56729730c25957d4eda8` replayed the same patch with
both native phases passing. It reused the two fresh Kotlin compiler range
proofs and their original acquisition timestamps. Rehashing the retained
118,392,919 bytes used no provider requests or charged response bytes.

Both phases selected the same Gradle-side
`org.jetbrains.kotlin:kotlin-compiler-embeddable:2.2.10` JAR. The collector
checked its publisher before the routine queue. After the SHA-256 sidecar
returned 404, seven ranged responses supplied the full 56,259,401-byte JAR.
Its SHA-256 matched both observed inputs. The packet verifier rehashed the
range bodies and checked the proof against both phase receipts using the
recorded publisher URL. Offline checks refused stale and modified chunks
without spending any provider requests.

The verified packet covered **277 of 277 selected archives per phase** at
**248 of 384 requests** and **170,533,939 of 268,435,456 bytes**. Both
1,042-query advisory phases completed, with 99 retained advisory IDs and
zero introductions or resolutions. The assessment recommends deferral for
a human security decision. The candidate still has 50 High and eight
Critical blocking findings under policy. The focused replay grants no new
risk acceptance, adoption, PR, or cutover authority. Raw evidence stays in
ignored `.maintenance/kotlin-gradle-compiler-proof/`.
