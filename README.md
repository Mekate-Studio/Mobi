# Mobi

`Mobi` is a public reference architecture repository for Kotlin Multiplatform
mobile work.

It demonstrates how to structure a modular shared Kotlin codebase, how to keep
native Android and iOS shells explicit while still sharing meaningful feature
state, and how to document architecture decisions in a way that stays useful as
the code evolves.

This repository is not trying to be:

- a polished product app
- a minimal starter template
- a CI portability showcase first

Those concerns still matter here, but the primary value of `Mobi` is the
architecture itself and the documentation around it.

## What Mobi Demonstrates

- modular shared Kotlin layers for core, feature, dependency wiring, and shared
  UI
- native Android and iOS shells consuming the same shared feature state
- shared async feature state modeled explicitly instead of with ad hoc booleans
- repo-owned build and release orchestration that stays understandable from the
  codebase itself
- architecture documentation through ADRs and focused reference guides

## Clean-Clone Quickstart

This checkout selects Kotlin Toolchain 0.14.1. See the
[draft adoption review and remaining decisions](docs/maintenance/evidence/2026-11-22-toolchain-0141-adoption.md). The development graph explicitly
selects Kotlin **2.5.0** and Metro **1.5.0**, with a matching standalone
Swift exporter. Delegated Android Gradle is pinned to **9.8.1**. See the
[Kotlin 2.5.0 adoption decision reference](docs/maintenance/evidence/2026-12-25-kotlin-250-decision-reference/decision-brief.md)
for the scoped local approval and remaining risks. Release/signing gates remain separate.
iOS development requires an
Apple Silicon Mac; shared Kotlin targets `iosArm64` devices and
`iosSimulatorArm64` simulators. Intel iOS simulators are outside Mobi's support
policy. App minimums are iOS 26.0 and Android 16/API 36; Android compile SDK is API 37; target SDK
remains API 36. These floors follow a configurable policy of one stable major
behind the latest reviewed stable release. See the
[mobile support workflow](docs/maintenance/mobile-support-policy.md) and
[adoption evidence](docs/maintenance/support-policy-validation.md).

Install Android platform API 37 and build tools 37.0.0, and review/accept the
Android SDK license explicitly before running Android jobs. See the
[local SDK setup](docs/reference/local-development.md#android-sdk-provisioning).

Install Ruby dependencies:

```bash
bundle install
```

Install the pinned static-quality tools explicitly on macOS (Xcode command-line
tools are required; the first run downloads artifacts and builds a private Ruby):

```bash
./scripts/ci/install_quality_tools.sh
```

Set a writable Kotlin Toolchain cache:

```bash
export KOTLIN_CLI_BOOTSTRAP_CACHE_DIR="$PWD/.kotlin-cache"
```

Run the main local smoke path:

```bash
./scripts/ci/run_job.sh android-build-debug
./scripts/ci/run_job.sh android-test
./scripts/ci/run_job.sh ios-build-debug
./scripts/ci/run_job.sh ios-test
./scripts/ci/run_job.sh quality-check
```

That path is the fastest way to validate that a clean clone can exercise the
same repo-owned jobs used by CI.

For the Android smoke jobs, the repository generates ignored local debug
signing files under `android-app/` if no Android signing material has been
provided. Release-oriented Android jobs still expect explicit signing inputs.

## Start Here

If you are approaching this repo as a reader first, these are the most useful
entry points:

- [Mobile Architecture](docs/reference/mobile-architecture.md)
- [Platform Direction](docs/reference/platform-direction.md)
- [Architecture Decisions](docs/adr/README.md)
- [How To Add A Feature](docs/reference/how-to-add-a-feature.md)
- [Local Development](docs/reference/local-development.md)
- [CI Validation And Release Candidates](docs/reference/ci-validation.md)
- [Secrets Reference](docs/reference/secrets.md)
- [iOS Gradle Bridge Migration](docs/reference/ios-gradle-bridge.md)
- [Quality And Dependency Maintenance Audit](docs/maintenance/README.md)

The iOS development path uses Kotlin Toolchain for KLib compilation and a tracked
Swift-export producer for generated native Home/Nearby APIs. Xcode owns the app,
native packages, tests and unsigned builds; one Kotlin archive also contains Shared UI. Gradle/unknown
iOS builder overrides refuse; rollback restores complete content first.
Credentialed iOS archive/export/TestFlight lanes are held pending separate
signed-delivery evidence and authorization. The hand-maintained iOS Gradle bridge
was removed in [PR #36](https://github.com/Mekate-Studio/Mobi/pull/36); complete
published Git revisions preserve content rollback. See the
[integration decision and trade-offs](docs/adr/0009-generated-swift-export-for-native-features.md).

## Repository Shape

- [`project.yaml`](project.yaml): Kotlin Toolchain workspace entry point
- [`shared-core/`](shared-core): platform-agnostic shared domain logic
- [`shared-feature-home/`](shared-feature-home): shared feature contract and
  state
- [`shared-feature-nearby-vehicle-map/`](shared-feature-nearby-vehicle-map): rider-centered map state and refresh policy
- [`shared-di/`](shared-di): shared dependency graph and composition helpers
- [`shared-ios-app/`](shared-ios-app): iOS composition and the shared UIKit entry point
- [`shared-ui-home/`](shared-ui-home): shared Compose UI for the home feature
- [`android-app/`](android-app): Android app shell
- [`ios-app/`](ios-app): iOS app shell
- [`tools/swift-export/`](tools/swift-export): tracked standalone exporter, pending Toolchain integration
- [`docs/adr/`](docs/adr): architecture decision records
- [`scripts/ci/run_job.sh`](scripts/ci/run_job.sh): repo-owned job dispatcher
- [`fastlane/Fastfile`](fastlane/Fastfile): build and release lanes

## Architecture And Operations

Even though this repository is not primarily a CI showcase, the operational
layer is still part of the reference architecture.

The main pattern is:

- GitHub Actions stays thin
- repository scripts own the job contract
- Fastlane wraps build and release commands
- Kotlin Toolchain remains the multiplatform build entry point

That keeps the runtime and release mechanics close to the architecture instead
of hiding them inside CI configuration alone.

Pull requests use conservative changed-path classification to avoid standalone
native app builds for behavior-only changes. Scheduled validation runs the full
test and release-configuration build surface for an exact `main` SHA. See
[CI Validation And Release Candidates](docs/reference/ci-validation.md) for the
selection rules, Apple test plans, and the distinction between an unsigned
nightly validation candidate and a credentialed release artifact.

## Linting and Static Analysis

The repository keeps quality checks behind repo-owned scripts instead of
pushing tool orchestration into CI or the Gradle bridge.

- `just format` applies Kotlin and Swift formatting
- `just lint` checks Kotlin, Swift (including package source), and repository shell files, including new nonignored files
- `just check` runs those checks once, then selected native jobs in an owned source copy; stage the full intended content first
- `just deps` records a pinned dependency inventory and explicit coverage gaps

The pre-commit hook uses `just check`'s script. CI's `quality-check` job uses
explicit static mode without local staging requirements. See
[static gate inputs and recovery](docs/reference/local-development.md#static-gate-inputs-and-recovery)
and [staged validation and recovery](docs/maintenance/third-slice-validation.md).
Use `./scripts/dev/check.sh --plan` to inspect the staged job selection.
[`quality-tools.json`](quality-tools.json) locks the analyzers, their private
Ruby/Java runtimes, artifact checksums and rule profiles. Quality commands verify
the installation offline; they never install or select tools from PATH.

The current tool split is:

- `ktlint` for Kotlin formatting checks and autofix
- `detekt` for Kotlin static analysis
- `SwiftFormat` for Swift formatting checks and autofix
- `SwiftLint` for Swift linting
- `ShellCheck` for repo-owned shell scripts

## Dependency Maintenance

The repo-owned assessment CLI is the adoption review path. Renovate proposals
are excluded from that path. The current Renovate configuration covers GitHub
Actions, Bundler, and Maven coordinates in Kotlin Toolchain module files.
See the [pinned extraction baseline](docs/maintenance/evidence/2026-12-25-kotlin-250-decision-reference/renovate-baseline.md).
Native iOS dependencies
such as TCA, Point-Free Dependencies, and MapLibre are declared in
[`ios-app/Dependencies/Package.swift`](ios-app/Dependencies/Package.swift), so
Renovate can manage them through its native Swift Package Manager support.
Metro runtime/compiler and Kotlin coroutines updates are grouped across Kotlin
Toolchain modules. The checked-in Renovate ceilings remain Metro <=1.4.5 and
Kotlin <=2.4.20. These limits on automated update proposals are separate from
the explicitly selected development tuple above: Kotlin 2.5.0, its matching
exporter and Metro 1.5.0. The app explicitly selects its Kotlin version instead
of inheriting the build tool's default. Compose 1.12.1 remains selected. The
[stable adoption](https://github.com/Mekate-Studio/Mobi/pull/254)
records that selection without widening Renovate's limits or global age policy.

The scheduled [compatibility watch](docs/maintenance/compatibility-watch.md)
measures the direct mobile baseline and reports bounded release discovery,
including published prereleases, and missing capabilities. Discovery does not
authorize adoption. Android builds retain Toolchain's delegated Gradle/AGP
bootstrap; the hand-maintained iOS bridge is retired. Historical bridge receipts
and contract fixtures retain their original scope. See the
[removal and recovery record](docs/maintenance/bridge-removal.md).

Install the pinned discovery tools once, then record a local inventory:

```bash
./scripts/maintenance/install_tools.sh
just deps > /tmp/mobi-inventory.json
```

To inspect the reviewed compatibility tuple and rehearse its direct path:

```bash
./scripts/dev/dependency_updates.sh assess-compatibility
./scripts/dev/dependency_updates.sh prepare-kotlin
./scripts/dev/dependency_updates.sh rehearse-compatibility direct-mobile --store compatibility
```

The [compatibility runner guide](docs/maintenance/compatibility-runner.md) separates
compile/link, full mobile and direct-path evidence, with review and cleanup steps.
The scheduled caller uses the current direct baseline; historical watch scope is separate.

The `just deps` command uses verified Node/Renovate pins for isolated native
extraction. It records declarations, locked packages and missing resolved graphs;
it does not fetch update catalogs or claim a clean vulnerability scan. Missing
tools fail with explicit setup guidance. The [inventory guide](docs/maintenance/dependency-inventory.md)
covers source-bound release/advisory evidence, failure states and recovery.
The inventory also includes the configured minimum-OS assessment. Use
`./scripts/dev/dependency_updates.sh assess-support` for the lightweight check.
Use `./scripts/dev/dependency_updates.sh assess-releases --inventory-only` for the
assessment baseline without contacting providers. See the
[release assessment guide](docs/maintenance/release-assessment.md) for running,
inspecting and resuming assessments.
Architecture, API, support-window and Toolchain-default changes require an impact
review and explicit adoption decision; the workflow does not automatically update
source or retire the bridge. The [support guide](docs/maintenance/mobile-support-policy.md)
explains source freshness, candidate rehearsal and per-project configuration.
The [executor guide](docs/maintenance/executor-guide.md) demonstrates independent
Kotlin/Elixir rehearsal fixtures and safe cleanup before real native rehearsal.

## Current Example Surface

The current sample app exposes three visible flows on both platforms:

- `Native Home`: a native shell consuming shared feature state
- `Nearby Map`: a lightweight native coordinate map consuming shared map state
- `Shared UI`: a shared Compose screen consuming the same home feature state

The home feature includes an asynchronous repository seam so both native shells
and the shared UI can exercise the same loading, success, and failure states.
The nearby map feature keeps map product rules in shared Kotlin while Android
and iOS draw a functional rider-centered coordinate map without requiring an
external map SDK or API key.

## Contributing And Support

- Use GitHub Discussions for architecture questions and design conversations.
- Use GitHub Issues for bugs, docs gaps, and concrete improvement requests.
- See [CONTRIBUTING.md](CONTRIBUTING.md) for contribution guidance.
- See [SECURITY.md](SECURITY.md) for security reporting expectations.

## Licensing

Code in this repository is licensed under the GNU Affero General Public License
v3.0. Documentation and brand/trademark handling are intentionally treated
separately. See the repository license files and notices for the current
details.
