# Selected classpath replay for Kotlin 2.5.0-RC to 2.5.0

The offline replay rederived selected classpath closure for both phases of
assessment `1508b24b0f3bed4f2b4668d75b1e6e5e` and its paired qualification
`6444371cca673819704fa5d4723be7bf`. The sealed compiler traces and effective
settings reproduced the exact selected arguments and input order. The replay
compared the derived bindings with the recorded receipts and reproduced both
closure results. Both runs of the replay emitted identical packets.

| Replayed evidence | Baseline 2.5.0-RC | Candidate 2.5.0 |
| --- | ---: | ---: |
| Explicit paths verified | 279 | 279 |
| Published libraries among explicit paths | 171 | 171 |
| Published AAR members among explicit paths | 93 | 93 |
| SDK JAR and local producer outputs among explicit paths | 15 | 15 |
| JVM compiler invocations with implicit inputs matched | 12 | 12 |
| Kotlin/Native invocations with bundled inputs matched | 8 | 8 |
| Selected plugins matched | 2 | 2 |
| Swift exporter JVM compile and runtime bindings matched | 8 / 18 | 8 / 18 |

The replay checked the retained publisher responses and checksum sidecars,
read the selected AAR members and Android SDK archive, rehashed both defining
compiler JARs from their retained chunks, and rejoined local producer snapshots
to the captured consumers. It also recomputed the native bundled library,
simulator link and host runtime evidence needed for closure. It verified
captured selections and recorded identities. No new builds ran.

In disposable copies, the CLI refused a missing baseline compiler trace, a
changed candidate library binding with recomputed packet and receipt digests,
and a one-byte change in a retained candidate compiler JAR chunk. All three
returned incomplete without crediting the pair.

Every replay preserved **237 of 384** requests spent in the original assessment
and made **zero** new requests. The separately retained compiler range proof
records its own historical 16 requests and 118,392,919 bytes. The replay
renewed no provider freshness. Closure applies to the captured qualification
scope. It grants no adoption, PR or workaround retirement authority.

Replay packets and controls stay in ignored
`.maintenance/kotlin-classpath-replay-proof/`.
