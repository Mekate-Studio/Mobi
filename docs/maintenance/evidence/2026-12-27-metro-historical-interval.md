# Metro 1.4.5 to 1.5.0 historical replay

The local release assessment bound the two exact stable GitHub publications,
their release notes and dates, exact tag refs and resolved commits, the full
endpoint tree delta, and the compiler and runtime publications on Maven Central.
The source interval is linear with 118 candidate commits and 713 changed paths.
The verifier derives the changed paths from both verified Git trees.

| Metro | Published (UTC) | Resolved Git commit |
| --- | --- | --- |
| [1.4.5](https://github.com/ZacSweers/metro/releases/tag/1.4.5) | 2026-09-24 15:15:00 | `0a5a42c5d7a700ec07ad545f674077576b318f4f` |
| [1.5.0](https://github.com/ZacSweers/metro/releases/tag/1.5.0) | 2026-10-26 05:18:41 | `ef9ddf2a5e16456bfbc4803cd87727b6cd9fad27` |

Both versions appear exactly once in the official Maven listing for each
coordinate. All four POMs give the exact coordinate and link their SCM to the
Metro repository. The POMs omit an SCM revision. Their binding is repository and
release-version identity. Artifact bytes and build provenance are outside this
replay. [Compiler metadata](https://repo.maven.apache.org/maven2/dev/zacsweers/metro/compiler/maven-metadata.xml),
[runtime metadata](https://repo.maven.apache.org/maven2/dev/zacsweers/metro/runtime/maven-metadata.xml)

| Pair | Guidance in Metro’s release tree |
| --- | --- |
| Metro 1.4.5 / Kotlin 2.4.20 | The inclusive Metro range begins at 1.2.0. Metro also lists Kotlin 2.4.20 among its CI-tested versions. [1.4.5 compiler compatibility](https://github.com/ZacSweers/metro/blob/0a5a42c5d7a700ec07ad545f674077576b318f4f/docs/compatibility.md) |
| Metro 1.5.0 / Kotlin 2.5.0-Beta2 | The inclusive Metro range begins at 1.5.0. Metro also lists Beta2 among its CI-tested versions. [1.5.0 compiler compatibility](https://github.com/ZacSweers/metro/blob/ef9ddf2a5e16456bfbc4803cd87727b6cd9fad27/docs/compatibility.md) |
| Metro 1.5.0 / Kotlin 2.5.0 | This is Mobi’s declared pair. The 1.5.0 release table has no entry for final Kotlin 2.5.0, so exact publisher guidance remains unproven in this packet. |

The successful run used disposable source based on
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The coordinator was interrupted
after its first official receipt. Resume preserved that receipt, the packet ID,
source and policy binding, deadline, and **384-request, 256 MiB** cap. The
final packet used **20 requests and 2,534,559 bytes**. A prior development
run stopped on the compatibility parser’s handling of the publisher’s
inclusive range. Its separate incomplete packet was retained.

| Control | Observed result |
| --- | --- |
| Edit the interrupted ledger counter | Resume refused before overwriting the checkpoint. Restoring it allowed the same run to complete. |
| Remove or change the compiler POM receipt body | Offline verification refused, then verified the restored packet. |
| Evaluate at a time past the receipt freshness window | Verification returned the stale-evidence blocker. |
| Reseal with a moved ref, changed runtime coordinate, changed compiler SCM repository, or changed compatibility blob | Evidence replay refused each modified packet. The original verified again. |

The final packet ID is `254f87976cc49cbe9194cca3443e8e81`. The report, summary
and raw receipts are retained in the ignored local proof directory. This is
historical upstream evidence only. Native qualification and adoption readiness
remain separate.
