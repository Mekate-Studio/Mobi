# Clocks app qualification with the generated Xcode lock

The disposable checkout at `e9c2a73115854e76ce5221ba56aba06404f6da99`
used `assess-releases --swift-mobile-from` with the verified
[Swift resolution packet](2026-12-26-swift-automatic-resolution.md).
The sealed six-catalog rotation selected the retained Clocks 1.1.1 →
`1.1.999999` fixture. It reused the generated Xcode lock and prepared the
same two-file patch with digest
`7b1f75fb341e4fdf9de941638b85d422a7ad08f964bcc774a9e6157b8b9ad05c`.

The first launch inherited a Maven mirror URL that did not match the sealed
catalog routes. It was stopped before the app checks completed, and its
owned workspace was cleaned. The corrected run used the fixture's recorded
endpoint and collected all six catalogs.

The baseline passed Android and iOS tests and debug builds. After the
baseline receipt was saved, the rehearsal interrupted the coordinator at
the start of the candidate check. Resume refused a changed retained lock.
Restoring its exact bytes let the same run reuse the baseline receipt and
start only the candidate phase. The ledger still held 21 requests and
5,760 bytes at resume.

The candidate then encountered HTTP 429 downloading the already-pinned
Robolectric runtime. That assessment sealed an incomplete qualification.
The same artifact returned HTTP 200 on the supported Maven Central mirror.
The retry separated the native build mirror from the preserved catalog
routes and enabled one bounded retry for build-artifact downloads.

That retry passed and reused the baseline, then stopped at the candidate's
14 GiB free-space preflight. It sealed a verified, incomplete packet at
21 requests. Local evidence was transparently compressed with byte-for-byte
checks to recover space for the next run. The same free-space guard applied.

Run `b97c99c9a07eb7e03a42e2753edbb8e2` collected all six sealed catalogs
and passed the baseline Android tests, Android debug build, iOS 27.3
simulator tests, and iOS debug build. Xcode selected Clocks 1.1.1 at
`82440fa0a8b1c381a6d1e8e0fc7bbba53ec63204` from the exact baseline lock.
The coordinator was interrupted at candidate startup. Resume refused the
changed candidate lock before writing the report or ledger. After the lock
was restored, resume reused the saved baseline receipt and started only the
candidate check. The provider ledger kept its original deadline and stayed
at 21 of 384 requests and 5,760 bytes.

The resumed candidate stopped at the 14 GiB free-space preflight before
either candidate app check. The packet verified with digest
`0ea4c3f31d5651e2fac7cac31065093cf34e05769ba33a7182ffec399c9c393c` and
records candidate qualification as inconclusive. The run cleaned up its
owned resources.

## Completed app qualification

After disk space became available, run `7e5bcaa84237a6a3e8aea6a40820324c`
used the same two-file patch. Baseline Clocks 1.1.1 and fixture candidate
`1.1.999999` each passed Android tests and the Android debug build, plus
iOS 27.3 simulator tests and the iOS debug build. Strict Xcode resolution,
the iOS tests and the iOS build recorded the exact Clocks revision and lock
digest in each phase. The candidate selected
`4fdd53b735a690f21478ab181c3351fb4f5f1f06` with generated lock digest
`55ebbc3ca855808a77bb3d70cd5ac1b08ffbed825f1b8a1797f35282a1fb3bd4`.

The coordinator was interrupted at candidate startup. Resume refused an
altered lock without writing the report or ledger. Restoring the original
bytes let the same run reuse its baseline receipt and execute only the
candidate check. The provider ledger binding, deadline and all receipts
matched before and after the interruption. It charged 21 of 384 requests
and 5,760 bytes.

The verifier accepted packet digest
`fb89a4bd44b3cafa11d2f12a287c78ba331e90e424c67300f22ddd7615956a8d`.
App qualification and cleanup were complete. The overall assessment
remained incomplete because the controlled catalog supplies no release
security evidence.

## Controlled source and advisory evidence

Run `c51372865203b35e49fb09892577626a` repeated the Android and iOS app
checks with the same patch and generated Xcode lock. It verified the
retained commits and trees for Clocks 1.1.1 and `1.1.999999`, recorded the
package manifest digest, and matched both OSV commit queries to their
respective app lock. The synthetic advisory `MOBI-FIXTURE-CLOCKS-1`
appeared only on the baseline. This is a fixture finding.

After interruption, resume refused a changed source response and a changed
advisory query response before writing the report or ledger. Restoring the
bytes let it reuse the passing baseline receipt and execute the candidate
checks. The verifier then rejected separate stale timestamps on a source
response, an advisory query response, and the advisory detail record.
Restoring the original packet and ledger bytes verified again with digest
`fd38c9e037e6a817e58cba78eef31078b412fae89f0bd76a8db5fe454f23785b`.

The paired app checks and cleanup passed. The same ledger kept its
binding, deadline and receipts throughout resume, charging 26 of 384
requests and 8,343 bytes. The five additional receipts cover two source
responses, two commit queries and one advisory record. Live release
security remains incomplete.

## All Swift lock pins

Run `72c01c424f3db03b09a20d7328227f40` used the same Clocks patch and
generated lock. The controlled source and advisory stages covered 16 of 16
pins in each phase. Fifteen pins were shared. Both phases verified the
MapLibre distribution archive checksum against the pinned Swift manifest.
Xcode confirmed the complete checkout set after resolution, simulator tests,
and the debug build. Android tests and debug builds also passed in both
phases.

The synthetic Clocks finding appeared only on the baseline. A synthetic
Swift Collections finding remained in both phases. Resume refused an
altered Swift Collections source response and an altered candidate advisory
batch. After restoring their bytes, resume reused the passing baseline and
ran only the candidate. Final verification rejected stale response
timestamps and a missing source receipt for the shared Swift Collections
pin. The restored packet verified again with digest
`3f57aa17189bef21121b1e1ab7839aa3b9ed27f0637ba9bc24dd88c5c6d93272`.

The original ledger binding, deadline, and receipts survived resume. It
charged 42 of 384 requests and 28,492 bytes. Those requests covered 21
catalog and interval reads, 17 distinct pinned sources, two advisory
batches, and two synthetic advisory records. Live release security remains
incomplete.
