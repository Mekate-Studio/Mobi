# Kotlin 2.5.0-RC to 2.5.0 opportunity and Swift-export replay

The exact RC-to-stable interval produced **no app change ready to adopt**.
The closest app-relevant change is Kotlin/Native initializer code generation.
There is one optional language experiment worth qualifying on Nearby's pure
state-policy code. All nine Swift-export workarounds remain active. The paired
app evidence still blocks strict Swift 6 support, and the selected Toolchain
has no qualified replacement for Mobi's producer.

This review used the same interval as PR #254. The endpoints are
`4eeec3a1fba47a3fbd807dcb0f482535fa8503ce` and
`9e595e8c8769c928d75875e38cf9daa27f10105e`. The sealed run
`1508b24b0f3bed4f2b4668d75b1e6e5e` covered the local Android host tests and
Debug build, plus iOS PullRequest simulator tests and the simulator Debug
build. The replay verified its recorded source interval, reran source matching
against the current checkout, and enumerated the active registry independently
of those matches. It found 46 changed upstream files, 88 local source matches
and 38 possible impact findings. These counts include lexical matches and
compiler internals. They do not measure app exposure or establish behavior.
The replay used retained native evidence. It did not rebuild the app, renew
evidence, or qualify signed delivery. [RC release][rc] · [stable release][stable] ·
[adoption decision reference](2026-12-25-kotlin-250-decision-reference/decision-brief.md)

## App opportunities

| Priority and disposition | Actual Mobi code | Benefit, cost and proof |
| --- | --- | --- |
| 1. Measure only if Native performance matters | [`SimulatedNearbyFleetRepository.fetchNearbyFleetSnapshot`](../../../shared-core/src/NearbyFleetRepository.kt#L39) indexes `snapshotTemplates`; [`SharedHomeScreen`](../../../shared-ui-home/src/HomeContent.kt#L30) is a real Compose consumer. | KT-91549 landed by RC2. The selected Native lowering skips superclass initialization for `Number` and `AbstractCollection` in the relevant path; its upstream regression test covers `Float.fromBits`, `Double.fromBits` and `ArrayList.get`. Mobi has list use and no direct authored `fromBits` call. Leave the app code as is. A performance claim needs a paired optimized simulator build and a trace that ties the measured work to this change. The existing Debug runs establish neither the affected call stack nor a speedup. [Issue][kt91549] · [implementation][native-fix] · [compiler test][native-test] |
| 2. Qualify an optional checker experiment | [`NearbyVehicleMapFreshnessPolicy`](../../../shared-feature-nearby-vehicle-map/src/NearbyVehicleMapFreshnessPolicy.kt#L6) returns decisions and new overlays that [`NearbyVehicleMapFeatureService.shouldRefresh` and `stateAfterTimePasses`](../../../shared-feature-nearby-vehicle-map/src/NearbyVehicleMapFeatureService.kt#L163) consume. | The 2.5 release line makes the marked-call return-value checker stable. In a separate slice, compare the current unmarked class with `@MustUseReturnValues class NearbyVehicleMapFreshnessPolicy`. A deliberately discarded `policy.shouldRefresh(...)` should produce the expected diagnostic while existing consumers compile. Run the existing freshness, stale-window and cancellation tests and check the exported API. This gives a targeted guard against discarding a pure decision. It adds a source annotation and may expose intentional discards. There is no observed bug here and no case for enabling full mode across the project. [Official checker guide][checker] |
| 3. Keep the existing Kotlin idioms | [`NearbyVehicleMapPresentationTest`](../../../android-app/test/nearbyvehiclemap/NearbyVehicleMapPresentationTest.kt#L26) uses positional destructuring for map entries. [`toNearbyVehicleMapPresentation`](../../../android-app/src/nearbyvehiclemap/NearbyVehicleMapPresentation.kt#L74) uses `?.takeIf` to retain location during revalidation. | Stable name-based destructuring leaves the current syntax positional in `only-syntax` mode. Rewriting `(reason, message)` as explicit aliases for `key` and `value` adds ceremony here. An experimental `ifOrNull` rewrite of the location fallback adds an opt-in without improving its semantics. Keep the code. If semantics change later, rerun the blocking and retained-snapshot presentation tests. [Release guide][language] · [destructuring design blog][destructuring] |
| 4. Defer exported-model changes | [`RiderLocation` and `VehicleLocation`](../../../shared-core/src/NearbyVehicleModels.kt#L14) carry two coordinates across Kotlin and Swift; [the simulator repository](../../../shared-core/src/NearbyFleetRepository.kt#L86) uses data-class `copy`. | Full value classes are experimental in this release and omit generated `copy`. A substitution changes a shared public model and needs Android and Native performance evidence, export and ABI checks, and proof that Swift constructors, equality and coordinate fixtures still work. No cost or correctness gain was established for these types. [Release guide][language] · [official value-class blog][value-classes] |

The interval also contains the Compose fixes for composable SAM recomposition
(KT-91414) and repeated cross-module `@JvmField` composable lambda access
(KT-91591). Mobi's authored [Shared UI](../../../shared-ui-home/src/HomeContent.kt)
uses ordinary composables. Its authored SAM interfaces are repository or graph
factories. The scan found no matching authored composable-SAM or cross-module
`@JvmField` call site. Keep Shared UI in the existing native composition and
Android validation. The scan does not clear binary dependencies. The Wasm,
TypeScript generation and Lombok changes do not match a maintained app
target or tool. No Mobi call site justified adopting `kotlin.math.TAU` or the
new reflection container API. [KT-91414][kt91414] · [KT-91591][kt91591] ·
[Compose lowering at 2.5.0][compose-fix] · [release overview][release-blog]

Swift export Beta, the Gradle DSL and Swift package generation are documented
release-line capabilities. They are distinct from source changes after the
selected RC. The release-tag design README describes the standalone
embeddable route but still carries older stability wording. The dated public
guide describes the Beta workflow. The exact RC and stable producer config,
Kotlin and Swift coroutine-support templates, and Swift runtime-support text
are byte-identical across the two commits. The official sample's retained
snapshot demonstrates both Gradle integration styles and coroutine consumers,
but its version catalog selects **2.5.0-Beta2** and coroutines **1.11.0**. Its
late interval changes add examples for inline functions and receiver lambdas,
which do not replace Mobi's direct producer or typed state. [RC design][rc-design] ·
[stable design][design] · [bridge implementation notes][bridges] ·
[Beta guide][export-guide] · [sample build][sample-build] ·
[sample catalog][sample-catalog] · [sample coroutine consumer][sample-async]

## Active Swift-export workarounds

| ID | Disposition for 2.5.0 and actual app evidence | Required qualification before a change |
| --- | --- | --- |
| IOS-10 | **Keep the custom producer.** [Toolchain task records and native assembly](../../../scripts/ios/build_swift_export.rb#L50), the [standalone entry point](../../../tools/swift-export/src/Main.kt#L13), and [project preflight](../../../scripts/ci/check_ios_project.rb) still supply the app's selected KLibs, export surface, module order and one Kotlin archive. The Beta guide and sample describe Gradle integration. KT-90738's package linking fix was already in the RC. KT-90005 concerns packages imported into Kotlin through `swiftPMDependencies`, which is distinct from Mobi letting Xcode own its native package dependencies. The sample supplies no Toolchain delivery proof. [Setup guide][export-setup] · [KT-90738][kt90738] · [KT-90005][kt90005] | Once a supported Toolchain delivery path exists, qualify it in a disposable copy. Verify a cold relocated Debug and unsigned Release app build, app and appTests graph, one Kotlin runtime, native Home and Nearby, Shared Compose service identity and resources. Keep delegated Android bootstrap intact. |
| IOS-08 | **Blocked on strict Swift 6.** [`swift_modules`](../../../scripts/ios/build_swift_export.rb#L134) uses Swift 5 only for `KotlinCoroutineSupport`. The source still wraps `KotlinBase` in `KotlinError`. Both retained strict probes report `KotlinRuntimeSupport` and `KotlinCoroutineSupport` blocked. KT-90266 is still listed in progress with no available version in the issue snapshot. The normal probe retains the producer's feature switches. [Runtime source][runtime] · [probe](../../../scripts/ios/check_swift_export.rb#L272) · [KT-90266][kt90266] | Require the full strict producer build and real application test path to pass on the supported compilers, including failure, cancellation, isolation and linkage. A diagnostic suppression or hand-edited generated source cannot substitute for that result. |
| IOS-02 | **Keep all four caller-isolation flags.** The [producer](../../../scripts/ios/build_swift_export.rb#L149) and checked [Home](../../../ios-app/src/Features/Home/HomeFeatureClient.swift#L5) and [Nearby](../../../ios-app/src/Features/NearbyVehicleMap/NearbyVehicleMapFeatureClient.swift#L6) clients retain `MainActor` ownership. In both historical phases, actor-owned refresh and Store reads passed, off-actor state transfers and unsafe containers were rejected, and the report recorded `KotlinCoroutineSupport`, `MobiCore`, `MobiHome` and `MobiNearby`. The guide describes Kotlin-side dispatching, which does not establish safety for Swift-side state transfer. [Swift mappings][mappings] · [actual-app contract](../../../scripts/ios/check_swift_export.rb#L181) | Rebuild the whole generated graph with a proposed upstream/default isolation recipe. Preserve allowed and rejected actual-app calls, reverse repository callbacks, state equality and lifetime, cancellation and one runtime. |
| IOS-17 | **Blocked on a supported Job bridge.** Both tagged Kotlin support templates delegate `SwiftJob` to `Job()`; the selected coroutines 1.11.0 source marks inheritance with `InternalForInheritanceCoroutinesApi`. Both retained native phases report the inheritance warning. KT-80305 covers general coroutine support, and KT-80970 covers cancellation. Neither identifies a replacement for this delegation. [Selected template][coroutine-kotlin] · [pinned Job contract][job] · [KT-80305][kt80305] · [KT-80970][kt80970] | Require a supported upstream implementation, then inspect generated source and the actual-app diagnostic/opt-in receipt. Run late completion, Kotlin and Swift cancellation, cancellation recovery, uncaught-error and lifetime checks on supported compilers. A disappearing warning alone leaves the contract unresolved. |
| IOS-07 | **Keep implementation-only import checking.** The selected [coroutine][coroutine-swift] and [runtime][runtime] templates still use implementation-only bridge imports. [`swift_modules`](../../../scripts/ios/build_swift_export.rb#L144) still passes `CheckImplementationOnly`. The module/export configuration changes do not supply a tested replacement for this check. | Qualify a narrower supported visibility recipe with public-API escape and hidden-layout rejection controls, then compile and link the actual consumer. |
| IOS-12 | **Keep private JVM temporary directories.** The [build driver](../../../scripts/ios/build_swift_export.rb#L160) and [generation subprocess](../../../scripts/ios/generate_swift_export.rb#L18) still set private `TMPDIR` and `java.io.tmpdir`. The RC-to-stable compiler interval does not establish a change to the selected Toolchain/analysis JVM launches or renew the historical dependency-risk decision. [Scoped decision reference](2026-12-25-kotlin-250-decision-reference/decision-brief.md) | Verify all affected JVM launches and descendants, exact selected dependencies and fresh publisher/advisory evidence before altering the control. |
| IOS-13 | **Keep serial native tests and scoped clocks.** [`NativeFeatureTests`](../../../ios-app/tests/NativeFeatureTests.swift#L6), the [Home tests](../../../ios-app/tests/Features/Home/HomeFeatureTests.swift) and [Nearby timer tests](../../../ios-app/tests/Features/NearbyVehicleMap/NearbyTimerLifetimeTests.swift#L16) still own `TestStore` and virtual-clock lifetimes. No changed Kotlin source supplies a replacement for Swift Testing, TCA or the test clock behavior. | Cold local and hosted tests and repeated parallel Home/Nearby runs must pass under the existing time limits and assertions. Retain the out-of-order negative control that fails without effect cancellation, and verify pending continuations drain. |
| IOS-14 | **Keep typed-domain fixtures and the independent Kotlin-origin controls.** [`IosInteropTestServices`](../../../shared-ios-app/test@ios/IosInteropTestServices.kt#L22) supplies typed repository failures, cancellation and uncaught errors. [`SwiftNearbyFleetRepository`](../../../ios-app/tests/Features/NearbyVehicleMap/NearbyRepositoryInteropTests.swift#L118) proves actual Swift repository success and ordinary error transport. The actual Kotlin service classifies an ordinary Swift error as `Unexpected` before the native fallback. The general exception issue and mappings guide do not prove that Swift can supply a typed `RepositoryUnavailable` failure through the current exported graph. [Mappings][mappings] · [pinned error bridge][runtime] · [KT-80971][kt80971] | Qualify the real reverse typed failure round trip and distinguish repository-unavailable, unexpected and cancellation before the native fallback. Preserve retained snapshot, retry and Kotlin-origin controls. Review any `KotlinStdlib` export expansion, actual app/test linkage, module count and one runtime separately. |
| IOS-16 | **Keep the explicit `Observations` closure.** [`NearbySceneHost.waitUntil`](../../../ios-app/tests/Features/NearbyVehicleMap/NearbySceneTestSupport.swift#L148) wraps the actor-bound predicate. This is a Swift compiler IR-generation case in hosted appTests. The Kotlin interval offers no matching fix, and the exact Swift upstream issue is still unverified. | Compare the explicit closure and direct function form in the actual optimized hosted appTests build, then run unchanged Nearby lifecycle and timer tests on the supported compilers. Type checking alone cannot exercise the failing IR path. |

The retained local qualification provides evidence for the existing recipe.
A future workaround change needs its actual-app check and an explicit human
decision. The first public Swift-export milestone KT-64572 and coroutine
milestone KT-80305 were fixed ahead of this interval. They describe the
availability of those capabilities. The specific strict-support, cancellation,
exception and inheritance contracts above still control the Mobi decisions.
[KT-64572][kt64572] · [KT-80305][kt80305]

Some registry paths point to older producer subfiles or pilot layout.
The links above identify the current maintained source. The registry and actual
build flags were left as recorded. The [release assessment runbook](../release-assessment.md#historical-rehearsal)
describes the source replay command.

[rc]: https://github.com/JetBrains/kotlin/releases/tag/v2.5.0-RC
[stable]: https://github.com/JetBrains/kotlin/releases/tag/v2.5.0
[language]: https://kotlinlang.org/docs/whatsnew25.html
[release-blog]: https://blog.jetbrains.com/kotlin/2026/12/kotlin-2-5-0-released/
[destructuring]: https://blog.jetbrains.com/kotlin/2026/05/the-road-to-name-based-destructuring/
[value-classes]: https://blog.jetbrains.com/kotlin/2026/12/value-classes-in-kotlin-2-5-0-and-beyond/
[checker]: https://kotlinlang.org/docs/unused-return-value-checker.html#mark-functions-to-check-ignored-results
[kt91549]: https://youtrack.jetbrains.com/issue/KT-91549
[kt91414]: https://youtrack.jetbrains.com/issue/KT-91414
[kt91591]: https://youtrack.jetbrains.com/issue/KT-91591
[native-fix]: https://github.com/JetBrains/kotlin/blob/v2.5.0/kotlin-native/backend.native/compiler/ir/backend.native/src/org/jetbrains/kotlin/backend/konan/lower/StaticInitializersLowering.kt
[native-test]: https://github.com/JetBrains/kotlin/blob/v2.5.0/native/native.tests/testData/codegen/fileCheck/kt91549.kt
[compose-fix]: https://github.com/JetBrains/kotlin/blob/v2.5.0/plugins/compose/compiler-hosted/src/main/java/androidx/compose/compiler/plugins/kotlin/lower/ComposableFunInterfaceLowering.kt
[rc-design]: https://github.com/JetBrains/kotlin/blob/v2.5.0-RC/docs/swift-export/README.md
[design]: https://github.com/JetBrains/kotlin/blob/v2.5.0/docs/swift-export/README.md
[bridges]: https://github.com/JetBrains/kotlin/blob/v2.5.0/docs/swift-export/compiler-bridges.md
[export-guide]: https://kotlinlang.org/docs/native-swift-export.html
[export-setup]: https://kotlinlang.org/docs/native-swift-export-setup.html
[mappings]: https://kotlinlang.org/docs/native-swift-export-mappings.html
[sample-build]: https://github.com/Kotlin/swift-export-sample/blob/5bc64e0cfe7941ccfcb1f738c5e5d9d0fa40d33e/shared/build.gradle.kts
[sample-catalog]: https://github.com/Kotlin/swift-export-sample/blob/5bc64e0cfe7941ccfcb1f738c5e5d9d0fa40d33e/gradle/libs.versions.toml
[sample-async]: https://github.com/Kotlin/swift-export-sample/blob/5bc64e0cfe7941ccfcb1f738c5e5d9d0fa40d33e/appleApp/appleApp/Features/CoroutinesView.swift
[runtime]: https://github.com/JetBrains/kotlin/blob/v2.5.0/native/swift/swift-export-standalone/resources/swift/KotlinRuntimeSupport.swift
[coroutine-swift]: https://github.com/JetBrains/kotlin/blob/v2.5.0/native/swift/swift-export-standalone/resources/swift/KotlinCoroutineSupport.swift
[coroutine-kotlin]: https://github.com/JetBrains/kotlin/blob/v2.5.0/native/swift/swift-export-standalone/resources/swift/KotlinCoroutineSupport.kt
[job]: https://github.com/Kotlin/kotlinx.coroutines/blob/1.11.0/kotlinx-coroutines-core/common/src/Job.kt#L119
[kt64572]: https://youtrack.jetbrains.com/issue/KT-64572
[kt80305]: https://youtrack.jetbrains.com/issue/KT-80305
[kt80970]: https://youtrack.jetbrains.com/issue/KT-80970
[kt80971]: https://youtrack.jetbrains.com/issue/KT-80971
[kt90266]: https://youtrack.jetbrains.com/issue/KT-90266
[kt90738]: https://youtrack.jetbrains.com/issue/KT-90738
[kt90005]: https://youtrack.jetbrains.com/issue/KT-90005
