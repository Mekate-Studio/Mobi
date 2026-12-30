# Historical Toolchain delegated Gradle and AGP source impact

The source-impact replay extends the [sealed Toolchain historical packet](2026-12-27-toolchain-historical-interval.md).
It selected seven source paths at the three pinned release endpoints and
checked the 11 unique blobs against their Git tree identities. Six files
had identical blobs in 0.14.0 and 0.14.1. The old final-phase launcher was
absent from both. The selected source changes were present by 0.14.0.

| Delegated input | Toolchain 0.13.0 | Toolchain 0.14.0 and 0.14.1 |
| --- | --- | --- |
| Gradle Tooling API catalog | 9.5.0 | 9.8.0 |
| `com.android.tools.build:gradle` catalog | 9.3.1 | 9.3.1 |
| Gradle installation | Delegated runner call | Explicit prerequisite downloads and extracts Gradle and passes the installation to the runner |
| AGP integration | Generated resource, asset and JNI paths set through the source-set API | Those same paths use the replacement helper. The plugin also supports configured repository URLs and gated core-library desugaring. |

The new installer reports download and extraction progress. Its directory
enters the delegated task's incremental cache key. The build, mockable
Android JAR and bundle tasks depend on the installer. Mobi reaches those
paths through its [debug build](../../../scripts/ci/run_job.sh#L31),
[Android test](../../../scripts/dev/android_test.sh#L147) and
[AAB package](../../../scripts/ci/build_android_aab.sh#L32) entry points.

Mobi's [delegated launcher](../../../scripts/ci/delegated_kotlin.rb) passes
its independent Gradle **9.8.1** URL and stages the checksum-verified archive
under the Toolchain downloader's URL-and-schema cache key. The launcher
enforces an owner-only Gradle user home before startup. A future Toolchain
change to the override or cache format would require rechecking that
launcher contract. The source replay establishes the cache handoff. Warm-
and cold-build timings remain unmeasured.

The retained plugin code still applies `com.android.application` and maps
the app SDK settings. Mobi declares compile SDK 37 and target SDK 36 in its
[Android module](../../../android-app/module.yaml#L33). An explicit
core-library desugaring setting is absent from that manifest. The
[historical delegated qualification](2026-11-21-toolchain-0141-delegated.md)
observed Gradle 9.5.0 → 9.8.0 with AGP 9.3.1 in both phases. Its transform
observer remained incomplete on 9.8.0. The source trace leaves runtime
output equivalence and transform coverage open.

The continuation kept run `ae29531db70b369a87b008c4a1437e4e`, the original
deadline, and the original charges of 18 requests and 8,163,812 bytes.
After 11 exact blob requests it spent **29 of 384 requests** and
**8,382,451 of 268,435,456 bytes**. The parent report and ledger remained
sealed. The attached packet digest is
`60aeab6eff1edefeadc260bed0f06ed41689ab443e2d2f9c9b9244cee7ba6c8b`.

Offline verification refused a missing response, a missing receipt, a
changed response, and changed blob bytes with a recomputed transport digest
and ledger seal. It accepted the restored copy. The refusals and replay
verification issued zero additional provider requests. Raw blobs, control
outputs and the attached packet remain in ignored local evidence.
