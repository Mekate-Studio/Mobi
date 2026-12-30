# Renovate replacement baseline

The pinned local extractor ran on a clean copy of `e9c2a73115854e76ce5221ba56aba06404f6da99`
after verifying `origin/main`. The [capture summary](renovate-baseline.json)
binds the source, verified installation, resolved configuration and extracted
manifests. The full inventory, including dependency entries and resolved rules,
is retained under ignored `.maintenance/renovate-baseline/inventory.json`.

## Rules observed

Renovate **44.93.5**, Node **24.21.0** and npm **11.19.0** were installed from
the repository's verified pins. The bundled resolver expanded
`config:recommended` and `:dependencyDashboard` to 735 package rules and
four custom manager definitions, including the two repository-defined
regex managers. It left zero presets unresolved. The resolved ignore paths
include vendor, dependency, example, test and fixture trees. The local
extractor and bundled resolver provide separate observations. Hosted platform
configuration and the hosted bot's installation status remain uncaptured.

Repository rules schedule proposals before 07:00 Monday, Europe/Copenhagen.
They set PR concurrency to five, add the dependencies label, enable the
dashboard and require dashboard approval for major updates. Grouping covers
GitHub Actions, Bundler, TCA with direct Dependencies, Toolchain module Maven
coordinates, Metro compiler/runtime (minimum two), Kotlin coroutines (minimum
two), and the Swift-export analysis runtime. Maven registries are Google,
Maven Central and the Gradle plugin portal, with the JetBrains override for
`com.intellij.platform:kotlinx-coroutines-core-jvm`. The two repository regex
managers read module dependency lists and annotation processors. Proposal
ceilings are Metro <=1.4.5 and Kotlin <=2.4.20. The development tuple is covered
by its own historical adoption decision.

## Manifest coverage

| Extracted manager | Files | Entries | Evidence and limits |
| --- | ---: | ---: | --- |
| GitHub Actions | 4 | 138 | 88 require a GitHub token, 15 lack a version and two report invalid versions. Entries are occurrences, including internal actions, expressions and runner-related declarations. |
| Custom regex | 6 | 26 | Toolchain module Maven dependencies and processors. Compiler settings and delegated Gradle are outside these regex patterns. |
| Swift | 1 | 5 | TCA, Dependencies, Clocks, Concurrency Extras and MapLibre. All five report a GitHub token requirement. The extraction did not attach the Xcode workspace lock to this manifest. |
| Bundler | 1 | 1 | Fastlane and associated Gemfile.lock. |
| Ruby version | 1 | 1 | Ruby 4.0.6 from .ruby-version. |
| Dockerfile | 1 | 1 | Eclipse Temurin image. |
| npm | 1 | 1 | Renovate's own dependency and npm lock. |

The extractor reported a fallback from RE2 to RegExp. Gradle and Gradle wrapper
appear in the historical fixture from before bridge retirement and did not
produce entries in this capture. Manager definitions with no selected entries
do not establish package coverage. The extraction did not run release lookups,
evaluate effective candidate eligibility, or generate patches or lockfiles.

Local discovery still verifies the npm lock and tool receipt, runs
`NativeExtraction` and reads `renovate.json`. The replacement must cover that
dependency as well as the hosted bot. Compare the replacement by manifest field,
registry, exact version identity, grouping and lock coverage. Prove scheduling,
manual runs, a visible bounded queue, eligibility and ignore rules, and guarded
patch and lock production before a separately authorized cutover. Existing
Renovate proposals are excluded from adoption input.
