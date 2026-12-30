# Renovate parity shadow

The pinned Renovate 44.93.5 inventory and Mobi's independent declaration
inventory were compared on the clean post-PR #254 commit
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The two inventories covered
identical source bytes. The comparison matched **173 of 173** occurrences.
A second comparison checked the implementation checkout against the same
dependency input hashes. See the [pinned inventory and configuration receipt](2026-12-25-kotlin-250-decision-reference/renovate-baseline.md).

| Observed manager | Renovate | Mobi | Matched |
| --- | ---: | ---: | ---: |
| GitHub Actions | 138 | 141 | 138 |
| Module Maven custom regex | 26 | 26 | 26 |
| Swift | 5 | 5 | 5 |
| Bundler | 1 | 1 | 1 |
| Ruby version | 1 | 1 | 1 |
| Dockerfile | 1 | 1 | 1 |
| npm | 1 | 1 | 1 |
| **Total** | **173** | **176** | **173** |

An occurrence is a manager, file, dependency name, current value and
datasource, with duplicates counted. Mobi additionally surfaces the
`ubuntu-slim` labels in the PR gate and nightly candidate workflow and an
implicit Ruby selector in the iOS build. Mobi ties omitted Ruby versions to
`.ruby-version` when present. Runner labels, Java and Ruby selections require
runtime compatibility review. The inventory includes the Swift and Bundler
lock bindings and the npm direct pin. The baseline had no active Gradle
manager results. Mobi records selected delegated Gradle separately, and AGP
and the actual build graph still require native evidence.

The pinned evaluator applied the resolved rules to all 173 occurrences. Its
synthetic major update rule required dashboard approval for each. The 93
token-required records (88 Actions and five Swift) were included only in
static rule projection. Two runner records carried `invalid-version` and 15
Ruby records carried `unspecified-version`. Controlled inputs exercised the
old Kotlin and Metro ceilings through Renovate's own version filter. The
historical controls admitted 2.4.20 and 1.4.5 respectively. At the observed
2.5.0 and 1.5.0 pins, the same controlled lists admitted zero successors.
Renovate local mode supports extraction and lookup. This comparison used extraction
evidence and did not ask for provider lookups, hosted PRs or generated locks.
[Renovate local platform](https://docs.renovatebot.com/modules/platform/local/).

## Effective behavior

| Surface | Effective Renovate baseline | Mobi behavior and evidence |
| --- | --- | --- |
| Schedule and trigger | Monday before 07:00 in Europe/Copenhagen. Hosted deployment and final overrides are unverified. | The existing Dependency Compatibility workflow runs Mondays at 05:23 UTC and supports manual dispatch. The local queue and assessment use the same CLI. 05:23 UTC falls after 07:00 in Copenhagen during daylight saving time. Schedule choice remains a cutover decision. |
| Queue and PRs | Dependency Dashboard with major-update approval and a five-PR concurrency limit. | The local queue shows dependency groups, candidate dispositions, and optional follow-ups. Completed assessments bind `queue.json` into the run and include its summary in the existing Actions report. The assessment qualifies one exact candidate or coupled set per run. A separate maintainer decision is required to adopt it and open its PR. Hosted dashboard and PR creation parity remain open. |
| Grouping | Grouped Actions, Bundler, TCA plus Dependencies, module Maven, Metro, and coroutines. | Keep Actions and Bundler grouped for review, TCA and Dependencies together in the queue, Kotlin and Metro aligned by compiler tuple, and coroutines staged together. Ordinary Maven coordinates qualify independently for attribution. A coupled Swift lock can be prepared for review. The existing native assessment accepts one exact supported Swift candidate per run. |
| Eligibility | Recommended preset rules, major dashboard approval, Java LTS selector rules and old Kotlin `<=2.4.20` and Metro `<=1.4.5` ceilings. The configured publisher registry override applies to the older IntelliJ Swift-export analysis runtime when present. | Adopted Kotlin 2.5.0 and Metro 1.5.0 are already past those ceilings. Compatibility, the seven-day release-age rule, evidence freshness, selected-graph security and maintainer approval govern adoption. Mobi retains publisher routing and explicit toolchain review for runner/JDK/Ruby selectors. Dynamic latest-tag, prerelease, and platform-specific filtering across all managers still need comparison. |
| Exclusions | Bundled ignore paths exclude dependency caches, vendor, examples, tests and fixtures. | The independent declaration extractor excludes those path segments. Ignored workflow shapes, Swift requirement styles and unsupported selectors surface coverage gaps. Selected native test dependencies remain part of the build graph. |
| Patches | Hosted Renovate can propose changes and invoke supported artifact updaters. The pinned extraction captures no such output. | Controlled inputs produced hash-bound diffs for general Maven, coroutines, Actions and Docker. Swift stages its exact `Package.swift` requirement and matching `Package.resolved` together. Bundler stages a supplied lock for the unpinned `Gemfile`. Both lock paths require the selected direct dependency and committed preimage; a mismatch blocks preparation. Real solver invocation on owned workspaces and hosted artifact equivalence remain unverified. |
| Self-dependencies | The current npm entry pins Renovate. | The independent inventory, local queue and patch preparation use Ruby and repo sources. The legacy `discover` path still uses the pinned Renovate binary and config. Optional rule projection also uses those pins. npm tool refreshes and Ruby/JDK/runner changes require their dedicated approval and validation. |

The schedule and dashboard behaviors are documented by Renovate. Swift
manifest extraction and lock generation are distinct operations.
[Schedule](https://docs.renovatebot.com/configuration-options/#schedule),
[Dependency Dashboard](https://docs.renovatebot.com/key-concepts/dashboard/),
[Swift manager](https://docs.renovatebot.com/modules/manager/swift/).

Subsequent controlled runs exercised real local solvers and assessment
resume for [Swift](2026-12-25-swift-resolution-resume.md) and
[Bundler](2026-12-25-bundler-lock-resume.md).

## Reproduce locally

```bash
./scripts/dev/dependency_updates.sh shadow-renovate --evaluate-rules \
  .maintenance/renovate-baseline/inventory.json
./scripts/dev/dependency_updates.sh assess-releases --queue-only --markdown
```

The optional rule projection verifies the installed pinned tool identity.
The baseline needs to be the retained raw inventory, and the dependency
inputs must match. Omit `--evaluate-rules` to compare declarations without
Renovate installed. The raw comparison, row-level rule output and contract
logs stay in ignored `.maintenance/renovate-shadow/`. Controlled patch cases
exercise ordinary Maven, coupled coroutines, Actions, Docker, Swift and
Bundler. They use deliberately fabricated versions and lock bytes.

## Evidence required before cutover

The [current completion contract](../maintenance-completion.md) defines the
focused maintenance scope. The criteria below record the earlier parity plan.

Confirm the actual hosted Renovate installation, effective overrides, manual
trigger path, dashboard, PR filtering and artifact configuration. Run a later
authorized live read-only comparison across the agreed manager families using
approved provider access and separate version, age, ignore, grouping,
security and graph results. Use the bot's observed queue as comparison
evidence. Adoption candidates come from Mobi's declared and resolved
inventory.

Complete bounded official discovery and native or ecosystem qualification
for general Maven, Actions, MapLibre, Bundler/Ruby, Docker and relevant tools.
Capture independent and coupled patch results using SwiftPM/Xcode and Bundler
solver runs on disposable workspaces. Prove the intended schedule and
maintainer queue access, then verify the clean-clone path with the legacy
discovery dependency absent. The hosted bot and repo tool/config removal each
require explicit cutover approval. The existing adoption, security,
workaround retirement, merge and delivery approvals remain in force.
