# Automated local release assessment

`assess-releases` collects official changes and qualifies a candidate in owned
copies of the current app. It writes one local packet; it creates no PR and
grants no adoption, age/risk exception, merge, signing or retirement approval.
Complete local assessment precedes approval for the exact packet and one
adoption PR, as defined in the [playbook](dependency-review-playbook.md).

The automation prerequisite remains open while required stages report gaps.
An incomplete packet is evidence of a blocker, not permission to resume manual
new-release investigation. The older [compatibility watch](compatibility-watch.md)
remains available for historical reviewed-tuple comparisons.

## Completion tracking

New packets include an informational `completion` matrix for the four stable
[maintenance milestones](maintenance-completion.md): official evidence,
selected-input provenance, security/provider coverage and approved adoption.
The existing summary shows their states and blocker-group counts; JSON retains
source identity, exact candidate scope, evidence paths, full gaps, supporting
stage states and recorded decisions. Known gaps are routed explicitly, unknowns
stay blocking, and absent candidate/phase/stage evidence is never treated as
complete. MNT-04 records the shipped TCA handoff as workflow evidence and
reports the controlled apply scope when available. Each candidate still
requires its own exact approval.

This is a view of existing evidence, not a new assessment or approval gate. It
adds no providers, jobs, schedule, completion percentage or authorization. The
existing assessment recommendation and prerequisite state are unchanged. The
matrix is included before sealing the new packet digest. Historical verification
reconstructs the recorded index version and preserves the original packet seal
and evidence timestamps.

Before sealing a qualified candidate, the assessment evaluates recognized
exclusion candidates against its paired evidence. The packet and summary
record a disposition for each finding. A supported disposition describes the
named local Android Debug scope and still requires maintainer approval.
Missing or mismatched evidence stays open, and every blocking finding remains
in the security stage.

When a sealed packet has missing paired archive proofs, run
`assess-releases --selected-archive-replay INPUT_JSON` to recheck them in the
normal CLI. The input names the sealed `assessment` report and a `receipts`
array of up to four sealed assessment or supplemental receipt reports.
The replay checks publisher routes, selected identities and the original
receipt timestamps for both phases. It uses a fresh bounded ledger for the
retained checks and leaves the parent packet and ledger intact. Use
`resume-release-assessment RUN_ID` after interruption and
`verify-release-assessment REPORT_JSON` to reproduce the disposition. The
replay retains the original native results and keeps the decision deferred.
For a captured pair sharing Kotlin 2.5.0, set `"verify_classpaths": true` in
the same input to replay the explicit and implicit compiler inputs and the
Swift exporter launch classpath. Runtime-only JARs need fresh whole-artifact
receipts for their exact classified or unclassified publisher URLs. The queue
checks each shared publication once for both phases. Missing or changed bytes
leave the classpath open in the replay packet.
With that check enabled, `"verify_embedded": true` also rechecks the
captured containers and their selected members. The paired comparison
shares fresh publisher responses and refreshes missing or stale responses
through the same bounded ledger. Packet verification replays from disk.
Set `"advisories_from"` to a sealed embedded-ownership replay for the exact
same assessment, alongside `"verify_classpaths": true`, to regenerate the
paired advisory plan. This reuses the embedded proof, checks fresh responses
by their exact query positions, and shares one OSV refresh queue for both
phases. Only missing or stale queries and finding records are refreshed.
After selected archives, classpaths, embedded members and target graphs all
verify, the advisory replay keeps earlier archive and exporter failures as
diagnostics. Active gaps from other checks still block the security stage.
The exposure review keeps the full advisory list visible. For a qualified
Swift dependency patch, unchanged Maven findings can proceed to maintainer
review when both phases agree on selected bytes, configuration, compiler
inputs, jobs, host and Android Debug APKs. New or changed advisories and
changed or unproven exposure still block. Unknown severity requires triage.
On a retained replay, `apply-release-adoption --check-live` reports the
security review disposition. Live eligibility still requires an official
candidate packet and the existing exact-packet approval handoff.
For an exact official Swift assessment, add `--swift-evidence-from REPORT_JSON`
alongside the normal component, version and Swift resolver input. The report
must be a verified advisory replay for the exact app inputs, declaration
edits and resolved pins. The assessment resolves the lock and runs both
native phases. It binds the exact generated lock bytes to the new packet.
An Xcode-generated change limited to the lock's `originHash` can reuse the
publisher receipts. The assessment
reuses matching publisher responses and rechecks selected archive identities
within the new run's bounded ledger. Resume uses that same ledger and source
references.
If an older assessment rejected that change before mobile qualification, add
`--swift-evidence-retry-from REPORT_JSON` in a second disposable checkout.
The retry preserves the refused packet and carries its run ID, charges and
deadline into the ordinary assessment.

## Run and inspect

Use the README's Apple Silicon/Xcode/Android setup, installed pinned quality
tools and the same reviewed native Java build as Mobile CI. Select `JAVA_HOME`
explicitly; a Homebrew alias is not an identity check. Set `ANDROID_HOME` to
the installed SDK. An explicitly selected supported Maven endpoint is retained
in the host receipt; there is no automatic endpoint fallback.
The repo's Android entry points stage a checksum- and size-verified Gradle
9.8.1 archive in Toolchain 0.14.1's download cache. Toolchain still owns
extraction, generated projects and AGP execution. A local assessment can
provide a retained publisher ZIP via `MOBI_GRADLE_DISTRIBUTION_ARCHIVE`; each
phase verifies it and stages it in its own cache.

Android launches require a Gradle user home owned by the runner account with
mode `0700` before Toolchain starts Gradle. The launcher secures the
checkout-managed home and requires those permissions on a custom home.
Hosted mobile caches store the Gradle `caches` subtree under a fresh
namespace. The Android job rejects any existing `daemon` directory at startup.
For a persistent local Gradle home, follow Gradle's registry recovery guidance
after known abnormal daemon termination.
[Gradle registry recovery](https://github.com/gradle/gradle/security/advisories/GHSA-pcp8-98xm-c6pr).
Credentialled or query-bearing Maven endpoint overrides are refused before a
host receipt is written. Optional
`MOBI_WATCH_GITHUB_TOKEN` is used only for public GitHub API requests, through
standard input, and never forwarded to builds or retained in evidence.

Content negotiation is provider-specific: the GitHub API receives its vendor
JSON media type; YouTrack and OSV receive `application/json`; raw artifact and
document hosts receive `*/*`. POST payloads retain JSON Content-Type. HTTP success
and failure receipts record `request_accept`; this describes the request,
without claiming the server's response format or granting parsing credit.
GitHub credentials remain confined to its exact API host through stdin.
Protocol/access errors stay incomplete within existing request/byte/deadline
bounds, with no alternate-media retry, credential forwarding or endpoint fallback.
curl's [size-limit exit 63](https://curl.se/docs/manpage.html#EXIT-CODES) records
`provider_response_size`; other transport failures retain their network state.
See [YouTrack's request headers](https://www.jetbrains.com/help/youtrack/devportal/yt-api-headers.html)
and [GitHub's media types](https://docs.github.com/en/rest/using-the-rest-api/getting-started-with-the-rest-api).

```bash
./scripts/dev/dependency_updates.sh assess-releases
./scripts/dev/dependency_updates.sh verify-release-assessment \
  .maintenance/release-assessments/<run-id>/report.json
```

To inspect the baseline without provider requests or a native build, run
`./scripts/dev/dependency_updates.sh assess-releases --inventory-only`.
Normal assessments save the same inventory in the ignored run directory and
bind it into the packet. It reads the declared Kotlin compiler with its exporter
companions, Toolchain, the Metro compiler/runtime pair, checked-in lockfiles,
the delegated Gradle pin and the CI JDK selector. It also reads the active
dependency-manager declarations, including exact Swift manifest requirements.
The selected native graph, including AGP, still needs native qualification.
Candidate catalog selection still uses the scheduled rotation. Native qualification
supplies the observed baseline and candidate graphs.

Run `assess-releases --official-catalogs-only` for fresh catalog coverage
through the default six-family coordinator. Supply the configured read-only
GitHub credential through `MOBI_WATCH_GITHUB_TOKEN` for acquisition. The
selection covers the six declared pins and the previously reviewed Kotlin and
Toolchain controls recorded in the packet. It reads bounded official release
pages, the applicable Maven listings and exact Git refs and commits for
scoped publications. The mode stops at catalog capture, before any candidate
assessment. After that checkpoint, `resume-release-assessment RUN_ID` and
`verify-release-assessment REPORT_JSON` replay the same receipts offline in
the original 384-request, 256 MiB ledger. Use the same Maven endpoint
configuration for acquisition, resume and verification.
[Official six-catalog rotation evidence](evidence/2026-12-28-official-six-catalog-rotation.md)

For an authorized live rehearsal, use
`assess-releases --live-candidate-rehearsal` in a disposable checkout. The
default rotation chooses at most one candidate with its normal age and
compatibility rules. A completed upstream stage is required before patch
preparation. The baseline receipt allows native resume to run only the
candidate phase. The assessment uses the original 384-request, 256 MiB
ledger through qualification and provider checks.

`assess-releases --continue-live-candidate REPORT_JSON` continues a verified
pre-patch Metro catalog refusal after a correction limited to the assessment
code. Use a second disposable checkout with identical app inputs and policy.
The continuation records the code changes, keeps the exact selected
publication, and carries the original run ID, receipts, charges and deadline
forward. The original report remains sealed.
[Live Metro rehearsal evidence](evidence/2026-12-28-live-metro-161-rotation.md)

For the recorded TCA 1.26.2 to 1.27.1 solver refusal, use
`assess-releases --continue-live-candidate REPORT_JSON --swift-resolver-input FILE`.
The continuation retains the exact candidate, original deadline and provider
charges. Use task-owned Swift mirrors of the baseline lock and the existing
MapLibre archive input. Fetches of the pinned TCA and Case Paths tags are charged
before acquisition. The resolver updates exact requirements in both the Swift
manifest and the Xcode project, then retains the Xcode-generated lock for native
qualification. Changed upstream workspace settings and Makefiles stay in the
build impact assessment with native checks. DocC tutorials are tracked as
documentation.

Use `assess-releases --metro-pair-from REPORT_JSON` in a disposable checkout
to rerun the qualified Metro 1.5.0 → 1.6.1 pair. The source packet binds the
exact baseline, publication, source interval and patch. The rerun starts a
fresh 384-request, 256 MiB ledger and prepares the same patch for a fresh
Android/iOS pair. Both phases feed one publication queue. The queue checks
retained checksums and archives against the new phase identities before reuse.
Identical fresh provider requests can reuse their original responses,
including the recorded Metro attestation 404s through their original
freshness window. Use the same Maven endpoint configuration as the retained
assessment.
[Metro paired security rehearsal](evidence/2026-12-28-metro-paired-security-replay.md)

For the sealed Metro pair, use `replay-release-assessment --toolchain-bootstrap
REPORT_JSON TOOLCHAIN_ATTRIBUTION_JSON` in a disposable checkout. Supply the
retained Toolchain 0.14.1 attribution bound by the repository's dependency
receipt. The command verifies the exact selected archive bytes in both native
captures and checkpoints each phase under the original assessment run ID.
Run the same command to resume. The original report and ledger are read-only,
and the replay makes zero provider requests. It reports the additional advisory
query count for follow-up.
[Metro Toolchain bootstrap replay](evidence/2026-12-28-metro-toolchain-bootstrap-replay.md)

Use `replay-release-assessment --metro-security-evidence REPORT_JSON
TOOLCHAIN_ATTRIBUTION_JSON BOOTSTRAP_CHECKPOINT_JSON RETAINED_KOTLIN_REPORT_JSON`
to continue that replay. The retained Kotlin 2.5.0-RC → 2.5.0 packet supplies
publisher and OSV receipts. The command matches the still-open selected
archives in both Metro phases before verifying the additional advisory query
set. Run the same command after interruption to revalidate the checkpointed
archive receipts and complete the shared advisory verification. The replay
uses the original ledger and reports retained evidence that falls outside the
Metro capture's freshness window.
[Metro selected archives and advisory replay](evidence/2026-12-28-metro-selected-archives-advisories.md)

Use `replay-release-assessment --refresh-metro-security REPLAY_CHECKPOINT_JSON
TOOLCHAIN_ATTRIBUTION_JSON BOOTSTRAP_CHECKPOINT_JSON` to open a fresh bounded
ledger for the exact Metro pair. The command revalidates the sealed native
captures and the selected publication plan, checkpoints publisher evidence,
and queries OSV once for the added shared set. Pass `--resume RUN_ID` with the
same inputs after interruption. `--verify-metro-security-refresh` takes those
inputs followed by `RUN_ID` and verifies the recorded result offline. The
finding delta covers the verified captured query sets.
[Fresh Metro publisher and advisory evidence](evidence/2026-12-28-metro-security-refresh.md)

Use `replay-release-assessment --metro-classpaths REPORT_JSON
TOOLCHAIN_ATTRIBUTION_JSON RETAINED_KOTLIN_REPORT_JSON REFRESH_REPORT_JSON`
to replay the sealed Metro classpaths. Supply the original paired Metro
assessment, its reviewed Toolchain attribution, the retained Kotlin
2.5.0-RC → 2.5.0 publisher packet, and the fresh Metro security report.
The command rederives both Metro phases from their captured invocation
arguments and local inputs, and checks the Kotlin 2.5.0 publisher bytes against
each phase's selected files. Repeating the same command resumes the phase
checkpoint in the existing refresh ledger. The replay makes no provider
requests.
[Metro classpath closure replay](evidence/2026-12-28-metro-classpath-closure.md)

Use `replay-release-assessment --metro-embedded-content REPORT_JSON
TOOLCHAIN_ATTRIBUTION_JSON RETAINED_KOTLIN_REPORT_JSON REFRESH_REPORT_JSON
CLASSPATH_CHECKPOINT_JSON` to verify the retained Metro embedded members in
the captured JARs. The replay checks each container's digest and class
inventory, reruns the publisher member comparisons, and joins those results
to the resolved outer archive and classpath evidence. Run the same command
to resume from a phase checkpoint under the existing refresh ledger.
[Metro embedded-content ownership replay](evidence/2026-12-28-metro-embedded-ownership.md)

Use `replay-release-assessment --metro-owner-advisories REPORT_JSON
TOOLCHAIN_ATTRIBUTION_JSON RETAINED_KOTLIN_REPORT_JSON REFRESH_REPORT_JSON
CLASSPATH_CHECKPOINT_JSON EMBEDDED_CHECKPOINT_JSON` to regenerate the pair's
advisory queries from the verified owners. The command keeps each retained
response tied to its exact OSV request and query position. It verifies reused
responses and requests only new or stale queries and advisory records. Run
the same command to resume the query checkpoint and ledger in the disposable
checkout.
[Metro owner-based advisory replay](evidence/2026-12-28-metro-owner-advisories.md)

Use `assess-releases --metro-ownership-from MANIFEST_JSON` in a disposable
checkout to record the historical Metro 1.5.0 → 1.6.1 pair and its
owner-based advisory comparison together. The manifest takes the same six
files as the owner-based replay, under `metro_report`,
`toolchain_attribution`, `kotlin_report`, `refresh_report`,
`classpath_checkpoint`, and `embedded_checkpoint`. An optional
`recheck_query` revalidates one exact query from the regenerated OSV set.

The command verifies and checkpoints the retained Android and iOS checks
before collecting security evidence. It binds the checks to the exact app
inputs and candidate patch and records reused queries and new provider
attempts separately. Run `release-assessment-status RUN_ID` to see the last
checkpoint, `resume-release-assessment RUN_ID` to continue within the
original 384-request and 256 MiB budget, and
`verify-release-assessment REPORT_JSON` to reproduce the finished result
offline. The historical qualification and publisher evidence keep their
original capture dates. The packet preserves outstanding assessment gates
and grants no adoption approval.
[Metro ownership and advisories in assess-releases](evidence/2026-12-28-metro-assess-releases.md)

Set `"service_provider_replay": true` in the same manifest to include a
compiler-service source-impact replay. It verifies the tag-bound source
descriptors and the publisher JAR's service and class bytes, then joins
recorded factory attempts to specific Kotlin/Native invocations using the
child PID, arguments, and execution window. Each phase checkpoints in the
assessment report. Resume revalidates the completed phase before advancing.
The scope records the selected JAR and Mobi source files for each joined
invocation. Direct JVM class origin, successful factory return, and
commit-to-binary attestation require further evidence.
[Metro compiler service impact replay](evidence/2026-12-28-metro-compiler-service-impact.md)

With service-provider replay enabled, set `"jvm_class_origin_replay": true`
to replay the captured `shared-core` Android main Kotlin compile for each
Metro version. The replay uses the captured Android SDK and Java identities,
the original Mobi Kotlin source hashes, and the compiler arguments with
inputs relocated to the assessment. It correlates the factory's HotSpot
class-load record with a factory attempt in the same JFR-recorded JVM. Each
phase records the defining JAR and file digest before saving its checkpoint.
It reuses retained publisher bytes and charges missing exact inputs to the
assessment ledger. The SDK comes from `ANDROID_HOME`, `ANDROID_SDK_ROOT`,
or the standard macOS SDK directory.
[Metro compiler factory JVM class origin](evidence/2026-12-28-metro-jvm-class-origin.md)

For the iOS simulator compile, enable service-provider replay and supply
`ios_jvm_class_origin_replay` in place of `jvm_class_origin_replay`. Give it
a `distribution` path to the retained Kotlin/Native 2.5.0 macOS ARM64 archive
and optionally a `maven_seed` path to the retained Maven-layout artifacts.
The assessment checks the archive against the pinned publisher digest and
verifies the compiler JAR and selected bundled KLibs against the captured
Mobi phase. It replays the captured `shared-core` simulator library compile,
joins the factory call and class-load origin in the same JVM, and checkpoints
each phase for offline verification. The local archive stays outside
provider transfer accounting.
[Metro iOS simulator JVM class origin](evidence/2026-12-28-metro-ios-jvm-class-origin.md)

With the iOS simulator class-origin replay enabled, set `"protobuf_replay":
true` to include the historical Metro metadata comparison. The assessment
checks the tag-bound `metro_metadata.proto` against the generated Wire fields,
enum values, and adapter bytes inside both publisher compiler JARs. It then
replays the captured `shared-core`, feature, and `shared-di` simulator
compiles in dependency order. The packet binds the rebuilt KLibs and records
the protobuf adapters called while writing and consuming Metro metadata.
Each phase checkpoints with the original provider deadline and counters.
[Metro protobuf metadata replay](evidence/2026-12-28-metro-protobuf-replay.md)

For the same historical Metro pair, enable `service_provider_replay` and
give `build_selection_replay` the paths `prior_report` and
`gradle_distribution`. Use the verified protobuf packet and the repo-pinned
Gradle 9.8.1 binary distribution. This reuses the paired native qualification
and verifies the prior class-origin and protobuf work. The replay compares
unsupported source endpoints with the published compiler and runtime
archives, preserves the distinction between resolved coordinates and
observed compiler inputs, and checks delegated Android launch commands
against the captured Gradle installation. Identical bytes embedded in
Gradle are recorded under its distribution. The result is scoped to the
resolved publications and captured build inputs and launches.
Each phase checkpoints under the original provider deadline and counters.
See the [Metro changed-file selection replay](evidence/2026-12-28-metro-build-selection.md).

With `build_selection_replay` enabled, add `factory_return_replay` for the
same Metro pair. Supply `distribution` and `maven_seed` for the retained
Kotlin/Native inputs, `sdk` for the retained Android SDK, `resource_jar`
for the captured app R JAR, and `android_seeds` for a JSON index mapping
archive SHA-256 digests to retained local files. The assessor checks the
selected archive identities before use, rebuilds the captured compiler
invocations with their dependency order, and records the factory's normal
return and defining publisher JAR in the same JVM. It preserves any
historical timing ambiguities and replays each eligible invocation separately.
Provider commit-to-binary attestation remains an independent evidence gate.
See the [Metro decision brief](evidence/2026-12-28-metro-decision-brief.md)
for the exact pair's blocking findings, exposure and mitigation costs.

For the same historical Metro pair, `delegated_gradle_replay` reuses the
verified factory-return packet and runs the Android Debug job in disposable
source copies. Supply `prior_report`, `maven_report` for the retained Android
cache seed, `toolchain_distribution` and `gradle_distribution` for the pinned
archives, and `android_sdk`. The host replay uses a loopback-only process
sandbox for Gradle IPC and resolves dependencies from verified local bytes.
It captures effective settings and accessor operations from both delegated
Gradle builds. A separate local fixture uses a real version-catalog accessor
and verifies the same observer records its generation. On interruption before
the phase checkpoint, a successful but unpublished Gradle attempt is kept as
evidence. Resume verifies the attempt's stopped daemons and starts the phase
with an empty owner-only Gradle home. A phase with missing registry or process
evidence requires review before reuse. These observations inform the scoped
security decision and keep publisher attestation open.

Set `bouncy_castle_replay` to `true` with `delegated_gradle_replay` and use
the verified delegated Gradle packet as `prior_report`. The new replay
observes the Kotlin Toolchain and delegated Android Debug JVMs, joins the
defining Bouncy Castle archives to the retained phase identities, and reports
class and method observations for the two Critical paths. A local digest
control proves the observer sees an ordinary provider call from 1.79. The
observations apply to the captured Android Debug JVMs. Standalone Lint and
the other native entry points retain their own evidence boundaries.

Set `netty_replay` to `true` with `delegated_gradle_replay` and use the
verified delegated Gradle packet as `prior_report`. The replay records the
verified Toolchain JARs that define the classes watched for all 15 retained
Netty advisories. It reports class loads and method entries by JVM for each
Android Debug phase. A positive control decodes a normal HTTP response in
memory using the pinned Netty client codec. The build uses verified local
Maven files in the loopback-only process sandbox. Its observations cover
that build configuration. Remote repository traffic, standalone Lint and
other entry points need their own evidence.

For the same Metro pair, set `maven_https_replay` to the verified Netty
packet path and enable `service_provider_replay`. The assessor reuses paired
native checks and starts with an empty artifact cache for one already-pinned
Maven JAR per phase. It runs the retained Toolchain resolver with the JDK's
default trust context, verifies the bytes against the retained publisher
checksum and both selected inputs, and records the actual HTTP client, trust
manager, hostname check and response decoder. The two HTTPS GETs share the
assessment's provider ledger. The assessor resolves the pinned hostname
before it enters the port-443 sandbox and retains the address-file digest
with the JVM evidence. TLS still validates the original hostname. A missing
phase receipt or recording blocks resume until the original evidence is
restored.

For an offline rehearsal of default selection in a disposable checkout, run
`assess-releases --rotation-fixture FILE`. Supply a schema-1 JSON fixture with
tag advertisements keyed by repository in `tags`, request/response pairs in
`responses`, and the controlled Metro runtime Maven fixture in `maven`.
The acquisition budget includes every fixture HTTP response and Git tag
advertisement. Resume uses the sealed input and original ledger. The fixture
has its own history and can qualify one synthetic Metro leaf JVM consumer.
See the [controlled rotation evidence](evidence/2026-12-26-default-rotation-rehearsal.md).

To let that rotation select the historical Kotlin 2.5.0-RC to 2.5.0 pair,
combine `--rotation-fixture FILE` with `--kotlin-pair-from REPORT_JSON`
and optionally `--kotlin-publications-from REPORT_JSON`. Use a disposable
checkout with the exact RC declarations and a catalog-only fixture without
the `maven` input. All six controlled catalogs must be collected and the
normal order must select the retained pair. The packet separates fixture
receipts from official evidence acquired for the historical pair and its
observed inputs. Paired Android and iOS qualification and all provider
acquisitions use the original run deadline and provider ledger on resume.

For the historical Toolchain upstream rehearsal, use
`assess-releases --rotation-fixture FILE` with a schema-1 fixture containing
`tags`, `responses`, and `toolchain_upstream`. For this fixture shape,
`toolchain_upstream` replaces `maven` and supplies the absolute `file`
and `packet_sha256` of the retained official Toolchain interval packet.
Use a disposable checkout with the pinned 0.13.0 wrapper files. The
default rotation collects all six catalogs and checks Toolchain
publication and source intervals with the same provider ledger. It
preserves the official packet's acquisition dates and rejects overrides
of its exact response routes. The [historical upstream rotation](evidence/2026-12-27-toolchain-default-upstream-rotation.md)
records the supported inputs and refusal controls.

Use `assess-releases --component NAME` to qualify the newest eligible release in
one component. The component names are `kotlin`, `toolchain`, `metro`, `tca`,
`clocks` and `concurrency_extras`. Append `--version VERSION` to select one exact
release from that component's official catalog. The requested release still
has to pass age, metadata and qualification checks. A missing or ineligible
version produces an incomplete result for that request. Exact selection
uses history separate from component and scheduled rotation.

For `tca`, `clocks` or `concurrency_extras`, `--swift-resolver-input FILE`
lets a rotation or component assessment generate the lock with Xcode before
app qualification. The schema-1 input maps locked package identities to
absolute local Git mirror paths in `mirrors`. Its `archive` record supplies
the absolute `path` and `sha256` for the pinned MapLibre binary archive.
The resolver uses file-only Git, checks the archive against the pinned
package manifest, and checkpoints baseline and candidate resolution within
the same assessment. It retains the solver lock and reuses a completed
baseline receipt on resume. See the [in-run resolution rehearsal](evidence/2026-12-26-swift-automatic-resolution.md).

Use `assess-releases --swift-mobile-from REPORT_JSON` to qualify the exact
patch and generated lock from a verified controlled Swift resolution packet.
The new assessment binds the retained packet, uses its sealed catalog and
local package inputs, and runs the normal paired Android and iOS checks.
Resume can reuse the completed baseline in the same run and ledger. Each iOS
phase records the lock digest and selected checkout revision before and after
the app checks. Official release security remains outside this rehearsal.
Use `--swift-mobile-build-maven URL` to select a supported Maven Central
mirror for building the pinned inputs. The sealed catalog keeps its
original routes, and resume retains the build endpoint.

For the controlled Clocks rehearsal, append `--swift-security-fixture FILE`
to bind source responses, two commit-scoped OSV batches, and synthetic
advisory records to the same ledger. Use a schema 2 JSON object to cover
every pin in both locks. Its `responses` entries carry `url`, `body`,
`captured_at`, and `request` for a batch. The previously retained schema 1
fixture remains readable for its single-package proof.

Verification compares each commit and tree with its retained mirror,
requires a query result for each locked commit, and checks Xcode's entire
checkout set after resolution, tests, and the debug build. The MapLibre
distribution's pinned manifest also binds the retained binary archive
checksum. Shared source responses are reused across phases. Stale captures
and changed response bytes are refused. The comparison remains controlled
evidence. Live release security and approval remain outside the rehearsal.

Run `check-adopted-swift-providers SWIFT_RESOLVER_INPUT_JSON` from a
checkout of the adopted revision to check the committed Swift app lock.
Supply the retained resolver input that names its mirrors and binary
archive. The command matches each pinned commit and tree to GitHub's Git
database, queries OSV by exact commit, and stores the original responses
and ledger under `.maintenance/adopted-swift-providers/`. It refuses an
edited app lock and looks up only the commits already in the committed
lock. Use `check-adopted-swift-providers --verify PACKET_JSON` to verify
the retained responses and freshness offline. See the [GitHub commit API](https://docs.github.com/en/rest/git/commits#get-a-commit)
and [OSV batch API](https://google.github.io/osv.dev/post-v1-querybatch/).

A schema 2 controlled Swift fixture can include `fail_once` with an exact
batch `url`, `request`, and `status` of `503`. The run pauses with a
charged provider failure and keeps its packet open for
`resume-release-assessment RUN_ID`. Resume reuses valid receipts and
tries the failed batch under the original ledger and deadline. This mode
uses the synthetic catalog and advisory responses throughout.

During a normal paired mobile assessment, the iOS tests and debug build
each record the lock digest and the revisions, trees, and package manifest
digests of their phase-owned Xcode checkouts. The assessment binds Swift
source responses and the existing OSV query batch to the checkouts that
agree across both checks. Shared source responses are reused within the
assessment ledger. Source lookups use the capacity remaining after the
existing archive checks. The report names missing, mismatched, or
unverifiable pins by phase. A transient Swift
provider failure can resume from the completed native result. New full-lock
Clocks rehearsals exercise the same checkout binding and resume behavior
with the sealed fixture, including a failure after native qualification.

An exact Swift assessment also accepts a pre-generated Xcode lock via
`--swift-lock FILE`. Both paths check the new lock against the official
candidate commit and current direct requirements, prepare both files, and
retain the lock bytes and digest for resume. The comparison and checks
operate on the paired manifest and lock. A missing or mismatched lock leaves
qualification incomplete.
Resume verifies the retained lock before touching the interrupted packet or
budget. When native qualification returns a result, packet verification also
binds its attempt checkpoint to that result. See the [controlled Swift
resolution and resume evidence](evidence/2026-12-25-swift-resolution-resume.md).

For a controlled offline Fastlane assessment, use
`assess-releases --component fastlane --version VERSION --bundler-input FILE`.
The JSON input uses `schema: 1` and absolute paths for `lock_file`,
`gem_cache`, and `ruby`. Supply the Bundler-generated lock alongside a
local cache of the locked gem archives, including the pinned Bundler gem.
The Ruby executable must match `.ruby-version` and support OpenSSL. The
run retains and verifies the exact lock, runtime identity and archive hashes.
Each phase installs locally with a frozen lock, checks the bundle and
loads Fastlane. The offline packet records official release provenance
and security as outstanding evidence. It does not enter the scheduled
rotation.

For one independently updatable Maven declaration, run
`assess-releases --maven-fixture FILE` with controlled inputs. The JSON file
uses `schema: 1`, the Maven `coordinate`, an absolute `java_home`, a
`published_at` map from version to fixture timestamp, and a Java `probe` with
a `MavenProbe.main` method that receives the selected version. Its
`responses` array binds each exact `url` and optional JSON `request` to
`body_base64`. Include fixture Maven metadata, POMs, JARs and their SHA-256
sidecars, plus exact OSV query responses and any returned advisory records.
Every acquisition uses the sealed local fixture. Unknown requests fail closed.
Qualification pairs the exact declaration edit with the verified JAR bytes and
the fixture probe. The packet records the missing official and app-wide
evidence. See the [controlled result](evidence/2026-12-26-maven-fixture-assessment.md).

For a controlled GitHub Actions rehearsal in a disposable checkout, use
`assess-releases --actions-fixture FILE`. A schema-1 fixture names one
declared action and supplies `baseline` and `candidate` records in `phases`.
Each record contains `ref`, `commit_base64` and `metadata_base64` for the
reference, raw Git commit object content and its single-file `action.yml`
fixture. The candidate reference is the full commit SHA of a direct child
of the fixture baseline. The assessment checks the exact workflow patch,
action inputs and the repo's changed-path contract in both phases. Catalog
responses use the sealed fixture and shared ledger. See the
[controlled Actions result](evidence/2026-12-26-github-actions-fixture-assessment.md).

`assess-releases --queue-only` produces an offline JSON review queue.
Add `--markdown` for the summary. Completed runs bind `queue.json` to their
report. Each optional entry in `maintenance-opportunities.json` records a
proposal, benefit, cost, source hashes and qualification checks. Its required
tuple and current sources determine whether the entry needs recheck. To
advance a follow-up, update that record with reviewed source evidence and
qualify the isolated change against the app. Approval applies to the exact
qualified diff. A queue entry itself grants no approval.

`review_routes` in the same queue assigns adopted declaration IDs to
maintainer roles. The offline Markdown and the scheduled assessment summary
show the same routes. The monthly pass covers dependencies outside the
six-family release rotation. Review urgent applicable advisories as they
arrive and record the disposition and next review against the queue.

| Monthly route | Evidence for a change |
| --- | --- |
| General Maven | Keep coroutines grouped. Verify publisher metadata, selected archive checksums and paired advisory changes. Qualify affected Android and shared/iOS consumers. |
| Direct Swift packages | Review Swift Dependencies independently of TCA and include iOS MapLibre. Resolve with Xcode, verify the manifest and lock diff, bind source and advisories, and verify any changed MapLibre binary. Qualify both app phases. |
| GitHub Actions | Bind old and new exact revisions, inspect changed inputs and permissions, and qualify the affected workflows. Prioritize actions with write, signing or delivery access. |
| Fastlane and Bundler | Use pinned Ruby and Bundler, verify the solver lock, changed gem archives and advisories, and exercise affected lanes without signing or publishing. |
| Java, Ruby and runner images | Review support windows and the Toolchain, Gradle and AGP tuple. Use cold native checks and qualify affected delivery lanes without publishing. |

Docker stays visible for review when an active consumer is identified. Each
proposed update requires current evidence for its own packet and exact diff.

`prepare-dependency-update SPEC_JSON` renders proposed edits to stdout
without running providers or changing the checkout. Supply `schema: 1`,
the `source_sha256` from inventory, a `manager` and `group` from its
occurrences, and a `targets` object keyed by dependency name with the
proposed `version`. Swift targets also need the proposed `revision`.
Digest-pinned Docker changes require the replacement `digest`. For Swift
and Bundler, include a `lock` object with the solver output as `content`,
its `sha256`, and the committed lock's `before_sha256`. Keep specs, patch
output and locks under ignored local evidence. The command checks exact
inputs and emits preparation evidence. See the [Renovate shadow](evidence/2026-12-25-renovate-shadow.md)
for the scope of the controlled proof.

```bash
./scripts/dev/dependency_updates.sh release-assessment-status RUN_ID
./scripts/dev/dependency_updates.sh resume-release-assessment RUN_ID
```

Status reads the last sealed checkpoint in the default local report directory.
Resume uses the original run ID, deadline, request count and byte charges. It
binds the source, Git identity, policy, Maven endpoint, history and exact
candidate. Provider requests are reserved before transport, including an
in-flight request interrupted before its response. Fresh verified bodies can
be reused. Stale or changed bodies must fit in the remaining budget.

Run `assess-releases --kotlin-pair-from REPORT_JSON` in an isolated checkout
selecting Kotlin `2.5.0-RC` to qualify the retained `2.5.0` candidate again.
The command checks the two upstream publications and advertised commits,
the paired Maven listings, and the exact retained patch. It can reuse the
immutable source interval when both commits match. It leaves other Kotlin
publications outside assessment scope. Use the same resume command and run
ID for interrupted qualification. The rehearsal grants no adoption authority.

The focused historical run sets a 90-minute elapsed deadline at creation,
with a 25-minute limit for each native check and a 10-minute reserve for
final evidence collection. It retains the same 384-request and response-byte
limits on resume. A passing baseline leaves an evidence receipt bound to
the exact source, patch, execution policy, tools, Xcode build and simulator
runtime. After an interrupted native attempt or a candidate check timeout,
one retry can use that receipt to start at the candidate. Changed evidence
blocks reuse. Both phases still run maintenance contracts on their own source
snapshots during the initial pair.

Add `--kotlin-publications-from REPORT_JSON` to name a verified prior packet
for the same Kotlin pair and patch. The new assessment reuses eligible fresh
publication receipts after checking their bodies against the observed inputs.
It rehashes fresh compiler range proofs when the named packet has them.
Otherwise it fetches both selected compiler JARs within its own ledger.
When both native phases select the same Gradle-side Kotlin 2.2.10 compiler
JAR, the assessment checks its publisher before the routine queue. If the
SHA-256 sidecar returns 404, it checks the full JAR in ranges and binds the
proof to both phases. The routine queue still prefers whole publisher bytes
for the Swift exporter classpath and reserves headroom for other selected
archive checks.
The named packet supplies evidence only. Its timestamps and decisions are
preserved. The new packet retains its own 384-request and 256 MiB ceilings.

If native qualification has started, resume checks the exact executor plan,
tools and policy. A completed pair can resume evidence collection without
rebuilding. An interrupted pair is retried once with fresh workspaces after
the previous attempt is shown to be quiescent and its disposable resources
are removed. The parent run retains both attempt identities and its original
384-request provider limit. Baseline failure remains inconclusive. A candidate
failure after a passing baseline belongs to the combined diff. The separate
publication queue continues to apply its own request and time bounds.

## Continue paired security follow-ups

Official paired Swift qualification that selects the same supported Kotlin
compiler and exporter in both phases checks capacity for their full publication
proofs before the routine advisory and archive queues. It acquires each
publication once. Completed priority proofs are checked from their retained bytes
on resume. An interruption can charge a request that did not produce a durable
proof. A retry stays in the same request, byte and deadline limits.

Use `assess-releases --followup-replay MANIFEST_JSON` in a disposable assessment
checkout to continue a sealed pair from retained local evidence. The manifest
names the original `report` and the matching `archive_proof`, `classpath_proof`,
`embedded_proof`, `advisory_proof` and `gradle_proof`. Keep the manifest and raw
evidence in ignored local storage. The replay automatically plans publisher
capacity, rebinds the captured archive and advisory evidence, and verifies the
retained delegated Gradle observations when the catalog or precompiled accessor
finding is present. The host scope proof requires both delegates in each phase
and the positive catalog observation. Normal official Swift qualification also
records the two delegated observer jobs during Android Debug so that the
advisory findings can be joined to the current native capture. The resulting
scope evidence leaves the policy's blocking findings intact.

Use `release-assessment-status RUN_ID` and `resume-release-assessment RUN_ID` on
the replay's checkpoint. The resulting `report.json` contains one recommendation
and the blockers that kept the exact candidate from eligibility. The original
run ID, patch and provider ledger stay bound. This mode checks retained evidence
offline. It cannot grant an exception, extend an expired provider window, or
make a historical packet eligible for live apply.

## Preview an exact packet

Run `preview-release-adoption REPORT_JSON` to inspect the review gate without
an approval file. A sealed deferral returns `deferred` with the recommendation
and reason and exits 2. This only checks the packet seal and stops before
patch validation or diff rendering. Use `verify-release-assessment` in the
packet's owning checkout to verify all retained evidence. A packet that passes
the applicable preview checks returns `approval_required` without a diff.
Use the `--rehearsal` mode for the controlled Maven fixture.

`preview-release-adoption REPORT_JSON DECISION_JSON` renders the verified
candidate diff and draft PR title and body to stdout. It checks the diff
against private copies of the preimages and revalidates the packet and decision
before returning. A maintainer preview requires a complete adoption
recommendation, passing paired qualification and completed cleanup. A deferral
blocks preview and controlled apply before rendering a diff or allocating a
write workspace. The command grants no adoption, retirement or PR creation approval.

The local decision file uses `schema: 1`, `kind: release_adoption_preview_decision`,
`decision: approve_preview`, `mode: maintainer_review`, a `reviewer` label
and an ISO 8601 `reviewed_at`. Its `binding` copies the report's `run_id`,
`packet_sha256`, `source_sha256`, `git`, and `policy_sha256`, plus the
selected row's `patch_sha256`. Within `binding.scope`, record the row's
`component`, `baseline` and `release.version` as `candidate`. Include
`coordinate` or `members` when the selected row contains them. Keep the
decision and preview under ignored local evidence. The reviewer label records
the decision's attribution for review. Approval to perform any live action
remains a separate maintainer decision.

Use `preview-release-adoption --rehearsal REPORT_JSON DECISION_JSON` with
`mode: controlled_rehearsal` for the controlled Maven packet. This tests the
same reference, freshness and patch checks while retaining the assessment's
incomplete state and provider limits. See the [controlled approval handoff
proof](evidence/2026-12-26-approval-preview.md).

### Check live apply eligibility

Run `apply-release-adoption --check-live REPORT_JSON` to check a single
official candidate packet or coupled set. The gate uses maintainer preview
and requires a complete stable adoption recommendation, fresh provider
evidence, and passing Android and iOS qualification from both phases. It
binds the paired executor result and check receipts to the assessment patch.
A deferred packet preserves its recorded reason. Historical rehearsals and
controlled fixtures cannot satisfy live eligibility.

Pass the existing maintainer preview decision as the second argument to
review the exact diff. A verified review returns `live_apply_eligible` and
`apply_binding`, which includes the diff SHA-256. The result still requires
a separate exact apply decision. This command is read-only and grants no
adoption, PR creation or retirement authority.

### Apply an approved official patch

The maintainer records a separate decision with schema `1`, kind
`release_adoption_apply_decision`, decision `approve_apply`, mode `live_apply`,
the reviewer, the ISO 8601 review time and the full `apply_binding` from the
live eligibility result as its `binding`. Keep both decision files in ignored
local evidence.

```sh
./scripts/dev/dependency_updates.sh apply-release-adoption --live REPORT_JSON PREVIEW_DECISION_JSON APPLY_APPROVAL_JSON
```

The command rechecks official packet eligibility, both decisions and the
bound Git and file identities before writes. It copies the assessed baseline
into an owned checkout, verifies both sides against the existing paired app
receipts, and compares the resulting diff byte for byte with the approved
diff. This reuses the sealed Android and iOS checks. On success it retains the
checkout and verified diff in the ignored transaction directory for maintainer
review. Writes to candidate files are confined to the transaction checkout.
PR creation and merge require separate decisions. Use the retained exact diff
for the handoff if the assessed baseline includes local changes.

Use `--rehearse-live` in place of `--live` with a separate decision in mode
`live_apply_rehearsal` to exercise the same verification and writes, then
restore the baseline and remove the disposable checkout. A rehearsal decision
cannot authorize a live apply. The rehearsal accepts `--interrupt-after-write`
immediately after `--rehearse-live` to stop after the first edit.

Recover an interrupted write with
`recover-adoption-rollback --live RUN_ID [REPORT_JSON]`. Pass the report when
invoking recovery from a different checkout. Recovery checks the owned
workspace and the exact prefix of edits written before restoring the original
bytes. It refuses to overwrite an unexpected checkout change.

### Apply a controlled packet

A successful `assess-releases --maven-fixture` records a `controlled_apply`
scope in the same packet. The scope covers the exact declaration edit, fixture
catalog and checksummed artifacts, paired leaf JVM checks, and fixture
advisory comparison. The top-level assessment retains its live evidence gaps.
The assessment output and `release-assessment-status RUN_ID` show this scope.

Run `preview-release-adoption --apply-rehearsal REPORT_JSON` to obtain the
packet binding. Review the diff with the existing preview decision schema
using `mode: controlled_apply_rehearsal`. The dry run returns an
`apply_binding` that also includes the rendered diff SHA-256. Use that
binding in a separate decision file with `schema: 1`,
`kind: release_adoption_apply_decision`, `decision: approve_apply`,
`mode: controlled_apply_rehearsal`, the reviewer and the ISO 8601 review time.

Run `apply-release-adoption --rehearsal REPORT_JSON APPLY_APPROVAL_JSON`.
The command refuses deferral, incomplete or stale evidence, and mismatched
approval before allocating a write workspace. It reruns both checks and
verifies the checked-out files and approved diff before retaining
`evidence/applied.diff` and `evidence/draft-pr.json` in the ignored run
directory. Successful runs remove the write workspace. Run
`recover-adoption-rollback --apply-rehearsal RUN_ID` after an interrupted
write. Maven leaf JVM and the retained Clocks Android/iOS checks are supported.
Live application and PR creation require separate authorization.

For the retained Clocks 1.0.6 to 1.1.1 packet, add `--retained-clocks` after
`--apply-rehearsal` for preview and after `--rehearsal` for apply. The generic
command binds the same separate approval to the historical manifest and Xcode
lockfile. It uses the retained host and Swift resolver inputs to run Android
and iOS tests and Debug builds on independent copies of both snapshots.
The native executor checkpoints under the original packet identity. The
transaction verifies the resulting phase receipts against the actual baseline
and applied source before recording the diff and draft. A repeat with the
same packet and check inputs can reuse a verified pair. Live advisory
reassessment stays outside the historical Clocks scope.

If the original local Git mirrors are unavailable, add
`--swift-resolver-input FILE` after `--retained-clocks` for preview and apply.
The replacement may change mirror locations while preserving the original
package identities and archive. The command checks those mirrors against both
locks before starting native work. The preview includes the replacement input
SHA-256 in the binding for the separate apply approval.

### Earlier rehearsal entry points

Run `rehearse-adoption-apply REPORT_JSON DECISION_JSON` with the controlled
Maven packet and the `controlled_rehearsal` preview decision to exercise the
earlier successful path. The command
applies the exact diff in an owned detached checkout and reruns the baseline
and candidate JVM checks. It revalidates the packet and decision, checks the
complete candidate source and Git identities, and compares the diff Git
reports for the edited file with the approved diff byte-for-byte. A successful
run retains `evidence/applied.diff` under its ignored rehearsal directory,
removes the disposable workspace, and reports `apply_verified`. It grants no
adoption or PR authority. See the [successful apply proof](evidence/2026-12-26-adoption-apply.md).

Use `rehearse-adoption-rollback REPORT_JSON DECISION_JSON` with that same
controlled Maven packet and rehearsal decision. The command allocates its
own detached checkout, rechecks the packet before applying the exact diff
and reruns the two sealed JVM checks. It then forces a failure, reverses
the diff, checks the restored bytes and removes the verified workspace.
The result, event history and check receipts stay under ignored
`.maintenance/adoption-rollback-rehearsals/`. A rollback refusal retains the
workspace for inspection. See the [apply and rollback proof](evidence/2026-12-26-adoption-rollback.md).

`preview-release-adoption --retained-clocks REPORT_JSON [DECISION_JSON]`
rehearses the historical Clocks 1.0.6 to 1.1.1 manifest and Xcode lockfile.
Use decision mode `retained_clocks_rehearsal`. The command verifies the
retained report in its owning checkout and binds the decision to both file
edits. `rehearse-adoption-apply --retained-clocks REPORT_JSON DECISION_JSON`
uses a disposable checkout, verifies the retained Android and iOS phase
receipts against the actual source snapshots, and retains the exact diff.
The paired evidence comes from the original native builds and tests.

Run `rehearse-adoption-rollback --retained-clocks --interrupt-after-write
REPORT_JSON DECISION_JSON` to stop after the manifest write. Run
`recover-adoption-rollback --retained-clocks RUN_ID` from the rehearsal
checkout. Recovery checks the journal and full source snapshot, restores
the known written files in reverse order, and verifies both original files
before cleanup. Unexpected bytes stop recovery for review. The retained
Clocks packet's security decision and live adoption remain outside the rehearsal.

Add `--interrupt-after-write` immediately after `rehearse-adoption-rollback`
to test abrupt termination with the controlled Maven fixture. The command
records the approved diff, baseline bytes and expected checkout identities
before applying the diff in its detached checkout. After verifying the candidate
bytes, it sends itself SIGKILL before the candidate JVM check starts.

Run `recover-adoption-rollback RUN_ID` from the rehearsal's owning checkout.
Use the run ID under `.maintenance/adoption-rollback-rehearsals/`. A fresh
process validates the journal and restores the verified preimage. After checking
the complete source and Git identities, it removes the disposable workspace.
Further invocations return the saved receipt. If interruption occurs during
candidate qualification, the command verifies ownership using the journal, the
supervisor receipt and the local process table. It stops the verified process
group and confirms that the group is empty before restoring any bytes. The
fixture supervisor also has a bounded fallback when it loses the coordinator.
Recovery refuses unexpected checkout edits or uncertain process ownership and
leaves the workspace for inspection. See the [post-write proof](evidence/2026-12-26-adoption-crash-recovery.md)
and the [interrupted JVM proof](evidence/2026-12-26-adoption-mid-jvm-recovery.md).

## Coupled candidate sets

Use `assess-releases --plan-candidate-set kotlin=VERSION,metro=VERSION` to see
the proposed pins and compatibility evidence without contacting providers.
The plan reads the Kotlin compiler and three exporter companion pins, the
Metro compiler/runtime pair, their shared module declarations, and the
delegated Gradle and CI JDK settings. AGP comes from a selected native graph.
A shared compiler path is a reason to qualify simultaneous changes together.

To assess the set, use `assess-releases --candidate-set kotlin=VERSION,metro=VERSION`.
Both exact versions must satisfy the existing official catalog and age checks.
The assessor records a separate upstream interval and source impact per member,
then composes one patch and runs one unchanged baseline against the combined
candidate. Assess a member individually with `--component` when you need
independent attribution. A set that changes Toolchain currently stops at the
delegated Gradle pin review. The launcher binds the Toolchain wrapper and
checksum and requires evidence for a new Gradle/AGP/JDK combination.

## Historical rehearsal

`replay-release-assessment REPORT_JSON` verifies a retained Kotlin packet,
candidate patch, native evidence and recorded advisory comparison without
provider requests. It reports the original request count and limit and retains
the baseline and candidate attribution. Historical replay establishes packet
integrity and reproducibility of the recorded comparison. Fresh host evidence
and adoption approval require their respective workflows.

Run `replay-release-assessment --selected-classpaths REPORT_JSON COMPILER_RANGE_RESULT_JSON`
to rederive classpath closure for the retained Kotlin 2.5.0-RC to 2.5.0 pair.
The second input is the `result.json` from the exact retained compiler JAR
range proof, beside its chunk bodies. The assessment policy must match the
historical packet. The replay verifies compiler arguments and selected input
identities, replays the library and plugin bindings, checks the SDK and
archive members, and recomputes the implicit and Swift exporter classpath
proofs for both phases. It returns an incomplete result for missing or changed
evidence. The result retains the original request count and 384-request
limit and uses zero new requests. See the [paired replay evidence](evidence/2026-12-26-kotlin-selected-classpaths.md).

Run `replay-release-assessment --advisories REPORT_JSON COMPILER_RANGE_RESULT_JSON TOOLCHAIN_ATTRIBUTION_JSON`
to replay the same pair's advisory evidence. Use the Toolchain distribution
attribution JSON bound by the packet and the tracked Toolchain dependency
receipt. The command rederives both query sets from the sealed native inputs,
verifies each response against its transport and phase receipts, and recomputes
the finding delta and blocking severity counts. It refuses missing or changed
responses and receipts that were stale within the original capture. The output
reports current receipt age separately and renews no evidence. The offline
replay uses zero additional requests. See the [advisory replay and controlled
retry evidence](evidence/2026-12-26-kotlin-advisory-replay.md).

Run `replay-toolchain-publication REPORT_JSON PINNED_RELEASE_JSON ARCHIVE_TGZ`
for the checkout's adopted stable Toolchain version. The retained report
supplies the official release catalog, Git tag advertisement and commit
response receipts from one run. The pinned release file may be the exact raw
response or the retained `url` and `body` capture. Both local wrappers must pin
the same archive SHA-256. The replay verifies the archive bytes and the version
and revision in its embedded build-info class without executing the archive.

Exit 0 records a historical binding and exit 2 records an evidence refusal.
The replay preserves the original 384-request ceiling and spent count and
makes zero provider requests. It refuses missing or changed inputs and
provider receipts outside the original capture window. It reports current
freshness separately and renews no receipt. The local archive has a separate
512 MiB inspection cap. Keep the output and raw inputs in ignored evidence.
See the [Toolchain 0.14.1 replay](evidence/2026-12-26-toolchain-0141-publication-binding.md).

Run `assess-releases --toolchain-catalog-fixture FILE` in a disposable checkout
to rehearse Toolchain publication and source intervals from its adopted pin.
Use a schema-1 fixture with `tags` for `JetBrains/kotlin-toolchain` and
`responses` with `url` and `body_base64`. Include the exact pinned release
body, adopted tag and commit, and controlled release, Maven and comparison
responses. The checker processes at most eight version rows. Its packet
records a binding or an explicit gap for each. Maven SCM metadata alone
leaves the publication and interval unresolved.

Use `release-assessment-status RUN_ID` and `resume-release-assessment RUN_ID`
after an interruption. Every route uses the sealed fixture and the original
384-request and 256 MiB ledger. `verify-release-assessment REPORT_JSON`
recomputes the catalog and intervals from the captured receipts. A verified
packet can have an incomplete assessment when the fixture contains refusal
cases. This mode runs publication and interval checks only. See the
[controlled Toolchain rehearsal](evidence/2026-12-27-toolchain-catalog-interval.md).

Use `assess-releases --toolchain-catalog-only` for fresh Toolchain
inventory in the default collector. Supply the configured GitHub credential
through `MOBI_WATCH_GITHUB_TOKEN`. It reads release pages, tags and Maven
metadata, and checks the exact adopted release and resolved commit.
The mode ends after the catalog and adopted-pin checks. The packet accounts for stable
and prerelease listings separately and records Maven-only publication gaps.
Use the usual status, resume and verification commands against the same
packet and ledger. See the [fresh catalog evidence](evidence/2026-12-27-toolchain-live-catalog.md).

Add `--historical-build VERSION` to inspect one exact development build
older than the adopted Toolchain. The build must occur exactly once in the
official Maven listing and have no corresponding GitHub release record.
The same ledger covers the official build-info, its resolved commit, both
versioned wrappers and the publisher archive checksum sidecar. The report
records the source claim and checksum declarations. See the
[0.14.0-dev-4632 replay](evidence/2026-12-27-toolchain-historical-development-build.md).

Add `--verify-archive` after `--historical-build VERSION` to check the
distribution archive. Add `--archive-file FILE` for an authorized local
copy. The local inspector requires the publisher checksum and checks the
embedded version and commit. The publisher path first records a bounded
HEAD receipt and checks the advertised size against the provider budget.
The [historical archive budget check](evidence/2026-12-27-toolchain-historical-archive-budget.md)
records the refusal and resume behavior for `0.14.0-dev-4632`.

Run `assess-releases --toolchain-history` in a disposable checkout to replay
the pinned Toolchain 0.13.0 → 0.14.1 transition, including 0.14.0. Supply the
configured read-only GitHub credential through `MOBI_WATCH_GITHUB_TOKEN`.
The command reads three exact publications and their tags, commits and trees.
It verifies both ends of each comparison and records divergence when the
older release is on a different branch. The changed paths come from verified
Git tree objects. This covers the complete endpoint file identity delta even
when the GitHub comparison response has a capped changed-file list.
[GitHub comparison API](https://docs.github.com/en/rest/commits/commits#compare-two-commits)

Status, resume and verification use the same commands as other assessments.
They retain the 384-request and 256 MiB budget. Packet verification replays
the captured responses offline. The scope covers the three historical release
records and their source intervals only. See the
[live Toolchain replay](evidence/2026-12-27-toolchain-historical-interval.md).

For the historical stable-note gaps, the default rotation accepts the
`toolchain_stable_history` fixture input containing the retained release
page and tag advertisement. The six controlled catalogs share one ledger
with the exact official historical requests. The replay checks versioned
publisher notes at each verified tag, records an explicit gap when they
are absent, and separately accounts for the non-versioned source ref.
[Toolchain stable notes replay](evidence/2026-12-27-toolchain-stable-notes.md)

Set `git_ancestry_fallback` to true inside this historical fixture input
to replay the two exact comparison gaps. On a compare HTTP 404 the CLI
collects bounded official parent records from the verified endpoint commits.
It proves graph closure before classifying ancestry and seals the endpoint
tree delta. Missing notes stay blocking.
[Toolchain Git ancestry replay](evidence/2026-12-27-toolchain-git-ancestry.md)

Set `publisher_notes_search` to `2` inside the same historical fixture
input to search the bounded JetBrains blog and documentation sources with
the current article parser. Exact-version matches bind to the corresponding
release ID and tag commit. Other notes gaps stay blocking. To replay a
completed publisher search with the current parser and the original
provider ledger, run:

```bash
./scripts/dev/dependency_updates.sh replay-release-assessment --toolchain-publisher-notes REPORT_JSON
```

[Toolchain publisher notes replay](evidence/2026-12-27-toolchain-publisher-notes.md)

Set `launch_publisher_notes_search` to `2` alongside
`publisher_notes_search: 2` to search the early Amper tag documents and
publisher indexes, calibrate against the 0.2.0 announcement, and follow the
original November announcement link from the December update. For an
existing launch-era packet that sealed the December article, the continuation
and its offline verifier use the original provider budget.

```bash
./scripts/dev/dependency_updates.sh replay-release-assessment --toolchain-launch-announcement REPORT_JSON
./scripts/dev/dependency_updates.sh replay-release-assessment --verify-toolchain-launch-announcement REPORT_JSON
```

[Amper launch-era search](evidence/2026-12-27-toolchain-launch-era-notes.md)

Normal Toolchain assessments require publisher notes for versions newer
than the installed baseline through the selected candidate. The catalog
preserves notes gaps outside that upgrade interval for review. A missing
in-range note blocks patch preparation and native qualification. Use
`interval_notes_controls: true` as the historical input option to replay
the refusal and adjacent-pass controls in the default rotation.
[Toolchain interval notes evidence](evidence/2026-12-28-toolchain-interval-notes.md)

Normal Toolchain catalogs keep numbered Maven-only development versions and
unresolved Maven prerelease entries visible. Selecting a known Maven-only
development version reports its refusal before candidate patch preparation.
A publisher-backed prerelease needs a canonical publication with the
prerelease flag, exact advertised tag and verified source interval. The
historical rotation can exercise these controls with
`toolchain_upstream.prerelease_controls: true`.
[Toolchain prerelease eligibility evidence](evidence/2026-12-28-toolchain-prerelease-eligibility.md)

Run `assess-releases --metro-history` in a disposable checkout to replay
Metro 1.4.5 → 1.5.0 using the configured read-only GitHub credential. It
binds both releases, their exact tag refs, commits and tree delta, the compiler
and runtime POMs in Maven Central, and the compatibility tables from the
release commits. Status, resume and verification use the same commands and
budget as other assessments. The scope is upstream historical evidence.
[Metro replay and refusal evidence](evidence/2026-12-27-metro-historical-interval.md)

For the exact adopted Metro 1.5.0 and final Kotlin 2.5.0 publisher
compatibility check, run:

```bash
./scripts/dev/dependency_updates.sh assess-releases --metro-history --exact-kotlin-pair
```

The check binds the tagged compatibility table, dated publisher documents up
to Mobi's adoption, and exact release-commit CI evidence. The Beta2 row
remains a refusal control for final Kotlin. Unmatched publisher evidence
leaves the claim open. The ordinary status, resume and verification commands
use the same ledger.
[Exact Metro and Kotlin compatibility evidence](evidence/2026-12-28-metro-exact-kotlin-pair.md)

Normal assessments that change Kotlin or Metro check the effective target
pair against the publisher's exact Kotlin row and inclusive Metro range
before preparing the patch. Offline candidate-set planning shows that the
publisher evidence is still required. Run the bounded historical controls
with:

```bash
./scripts/dev/dependency_updates.sh assess-releases --metro-history --candidate-planning
```

[Metro candidate planning controls](evidence/2026-12-28-metro-candidate-planning.md)

For the upstream-only six-catalog rehearsal, use
`assess-releases --rotation-fixture FILE` with `metro_planning_upstream`
set to `true` in the schema-1 fixture. The owning checkout must declare
Kotlin 2.5.0-RC and Metro 1.5.0. The mode uses the configured read-only GitHub
credential for the pinned compatibility table. Fixture routes supply the six
catalogs and both members' upstream control responses. It records the
historical refusal and the controlled coupled plan before collecting member
evidence. The normal status, resume and verification commands use the same
packet. This mode stops upstream of patch preparation.
[Six-catalog evidence](evidence/2026-12-28-metro-six-catalog-planning.md)

Add `--mobi-from REPORT_JSON` to the historical Metro command to verify the
compiler JAR, common and JVM runtime JARs, and both Apple ARM64 KLIBs for
each endpoint against Maven Central module metadata. Supply a verified
historical Mobi Kotlin 2.5.0-RC → 2.5.0 packet with paired native checks.
The verifier checks its adopted manifest hashes and matches the compiler
and runtime bytes selected in the candidate Android and simulator checks.
Keep the named retained packet and its owning checkout available for resume
and offline verification.
[Metro archives and adopted pair evidence](evidence/2026-12-27-metro-archives-adopted-pair.md)

To check publisher attestations, run the continuation from a disposable
checkout using the sealed historical archive report.

```bash
./scripts/dev/dependency_updates.sh replay-release-assessment --metro-attestations REPORT_JSON
./scripts/dev/dependency_updates.sh replay-release-assessment --verify-metro-attestations REPORT_JSON
```

The first command requires the configured read-only GitHub credential.
Repeat it to resume a provider interruption within the archive packet's
original deadline and budget. If GitHub returns bundles, use the installed
GitHub CLI and provision an independently trusted local Sigstore root with
`--trusted-root FILE` when starting the continuation. Offline replay verifies
the output against the sealed continuation. An incomplete result uses exit
status 2, including when a provider cannot supply attestations.
[Metro attestation continuation](evidence/2026-12-27-metro-publisher-attestations.md)

When the default workflow selects Metro and binds the release interval, it
checks the compiler and runtime archives and records publisher attestation
per archive. Set the boolean `metro_publisher_attestation_required` in
`maintenance-policy.json` to require verified attestations for the candidate
archives. The default is optional. Unavailable evidence stays open, and the
required policy blocks patch preparation. To verify returned bundles offline,
provide a trusted Sigstore root through `MOBI_METRO_TRUSTED_ROOT`; the
assessment seals its digest for resume and verification.
[Default Metro controlled rehearsal](evidence/2026-12-27-metro-default-attestation.md)

The historical Swift rotation uses `assess-releases --rotation-fixture FILE`
with one sealed historical input. The `clocks_upstream` input covers
Clocks 1.0.6 → 1.1.1. The `concurrency_extras_upstream` input covers
Concurrency Extras 1.3.2 → 1.4.3 and adds the retained Xcode workspace
states and offline SwiftPM manifest-selection traces. The `tca_upstream`
input adds TCA 1.26.0 → 1.26.2, the legacy XCTest Dynamic Overlay
1.10.0 → 1.13.1 update and the new Issue Reporting 2.1.2 lock entry.
It checks both direct TCA declarations and the reporting dependencies and
product owners selected by SwiftPM. The historical lanes use the shared
verifier to bind the retained locks and manifests to official release
records, tag refs, Git trees and source comparisons. The official requests
use the configured read-only GitHub credential within the same ledger as the
controlled catalogs. The usual status, resume and verification commands
preserve that packet and budget.
[Clocks historical replay](evidence/2026-12-27-clocks-default-historical-interval.md) ·
[Concurrency Extras historical replay](evidence/2026-12-27-concurrency-extras-default-historical-interval.md) ·
[TCA historical replay](evidence/2026-12-27-tca-default-historical-interval.md)

To qualify the historical Clocks pair, add `"clocks_paired_qualification": true`
to the JSON rotation fixture and supply the retained local package mirrors
and pinned binary archive with `--swift-resolver-input FILE`. Use a disposable
checkout with the original 1.0.6 manifest and lock preimages. The planner
matches its two-file patch against the historical adoption bytes before it runs
the paired Android and iOS checks. Xcode resolves the exact lock in each phase
and records all 16 checked-out revisions. The native checkpoint reuses the
verified baseline when the candidate phase resumes. This historical mode
leaves current advisory assessment and adoption approval separate.
[Historical Clocks paired qualification](evidence/2026-12-28-clocks-historical-native.md)

Run the delegated Gradle and AGP source-impact replay against that sealed
historical report.

```bash
./scripts/dev/dependency_updates.sh replay-release-assessment --toolchain-source-impact REPORT_JSON
./scripts/dev/dependency_updates.sh replay-release-assessment --verify-toolchain-source-impact REPORT_JSON
```

The first command acquires only the selected Git blobs while the original
assessment deadline and budget permit. It uses `MOBI_WATCH_GITHUB_TOKEN` for
the exact blob requests. Its continuation lives beside the original report
and carries forward that run's request count, byte charges and deadline. It
reuses captured blobs when resumed and keeps the original report sealed.
The second command recomputes the trace offline and refuses missing or
changed blobs. See the [delegated source-impact replay](evidence/2026-12-27-toolchain-delegated-source-impact.md).

To rerun source matching for a retained Kotlin interval against the checkout
that selects its candidate tuple, use:

```bash
./scripts/dev/dependency_updates.sh replay-release-assessment --source-impact \
  .maintenance/release-assessments/<run-id>/report.json
```

This mode checks the recorded upstream references and emits the source matches
and the complete active workaround checklist. Review the matches against actual
call sites before assigning a disposition. See the
[Kotlin 2.5.0 opportunity replay](evidence/2026-12-25-kotlin-250-opportunity-replay.md)
for an example that uses retained native evidence and official sources.

## Publication queue recovery

Interrupted publication work can be continued locally with:

```bash
./scripts/dev/dependency_updates.sh resume-release-publications \
  .maintenance/release-assessments/<run-id>/evidence/publication-queue.json
```

This recovery command checks current source/Git/policy, the passing qualification
result, both original phase provenance files, the compiler traces when bound
by the checkpoint, phase specifications, registry, raw body hashes and original
receipt freshness before issuing requests. It writes
a separate scoped result and exits 2: it renews neither the original assessment
packet nor advisory coverage or approval, and runs no native jobs. Changed,
symlinked, stale/future or expired evidence refuses. The queue's ten-minute wall
deadline and original assessment deadline survive restart; after expiry run a
fresh full assessment. No recovery result authorizes adoption.

Under aggregate byte pressure, whole-file checksum sidecars can use a
512-byte reservation when the standard 4 KiB reservation will not fit. The
same exact URL, checksum parser and receipt checks apply. An oversized
compact response stays pending and retains its charged reservation. Other
eligible publications continue within the original request and byte limits.

The local queue can reuse up to 128 whole-file checksum responses across
four prior sealed assessments in the same checkout. The cache keeps the
original sources used by the latest run ahead of unused history. Reuse
requires the exact selected publication URL, the current evidence policy,
a matching body digest and selected fingerprints, and the original
retrieval time within the freshness window. The checkpoint records the
original source of each retained receipt so recovery can verify it after
the cache changes. Misses use the existing bounded acquisition. Maven
archive members and advisory data retain their existing collection paths.

The compiler range verifier retains its hashed chunks below the specified
local output directory. With the documented `.maintenance/compiler-jar-ranges`
output, the next full assessment can read the latest matching proof. It
streams the original chunks again, checks each chunk and whole-file digest,
and compares the registry, policy, selected path, version, phase and length
against the new capture. Both original publisher receipts must still be
within the existing release-evidence freshness window. The queue records the
proof digest and original acquisition cost separately from the current run.
A stale or invalid proof leaves the publications on the normal queue path.
Advisory collection still runs for both new query sets.

The follow-up archive check can use a compiler library's receipt for the
same primary JAR when comparing an unambiguous archive claim. A SHA-256
sidecar must still match its retained body digest. Whole-artifact evidence also
compares byte length. The 32-claim acquisition limit applies to unresolved
claims. When the publication queue is pending, the archive check can reuse
existing receipts and defers new requests.

Archive follow-up prioritizes captured compiler and delegated resolver byte
bindings. It also recognizes opaque JARs selected by the executed Gradle
settings classpath when the archive fingerprint matches that selection and the
Toolchain bundle's canonical filename matches the embedded coordinates.
This second tier establishes selection. Publisher verification still compares
the exact bytes. Embedded claims in differently named containers fall outside
the settings proof. A missing sidecar can trigger one capture-sized JAR request
when the phases agree on the build selection, publication, and fingerprint.
The paired run shares at most four fallback attempts under an
8 MiB fallback total. Fallbacks count inside the existing archive reference
limit and the overall request and byte budgets. Verification requires a
matching SHA-256 and length. See the [paired fallback evidence](evidence/2026-12-17-archive-jar-fallback.md).

The assessment can reuse fresh publisher bodies from up to eight cache
records under `.maintenance/archive-jar-fallback`. Register a local paired
proof via `AssessmentArchiveJarCache#remember` with its directory, proof
SHA-256 and the run ID of its sealed source assessment. Use
`AssessmentArchiveJarCache#remember_group` with two or three proof references
from the same sealed assessment to share one record. Each pass keeps its
original proof and acquisition limits. Each cache record can read at most
8 MiB of JAR bodies. Reuse rehashes each body and requires an exact match
to the archive fingerprint selected in both new captures. It preserves
the original provider retrieval time and leaves advisory acquisition
independent. A partially completed pass can
contribute the matched live downloads. A scoped pass that verified a JAR
after a successful checksum response can register both original receipts.
Use `archive_jar_with_checksum` with `checksum_receipt_sha256` in the paired
result. Reuse rechecks the checksum response and JAR body under the same age,
request, and byte limits. The usual assessment still acquires JAR bodies
only as bounded fallbacks when the sidecar is missing. See the
[paired archive reuse evidence](evidence/2026-12-17-archive-jar-reuse.md).

### Selected JARs above the ordinary response limit

A primary JAR selected with the same SHA-256 and length in both phases can
use range reads after a recorded publisher checksum 404. The assessment
tries at most one oversized JAR in the archive follow-up. It uses the
configured registry, the original 8 MiB response limit for each chunk and
the existing whole-assessment budget. Every chunk must agree on the exact
archive length and strong ETag. The concatenated bytes must match the
selected SHA-256 and length before either phase gets credit.

A warm assessment rechecks the original chunks from
`.maintenance/selected-archive-ranges` and joins them to both new selections.
It keeps the original provider retrieval time and still refreshes advisories.
A sealed local packet with a qualifying checksum 404 can also seed this
cache using the pinned Ruby and the same configured Maven endpoint.

```bash
ruby -r ./scripts/maintenance/lib/release_assessment \
  -r ./scripts/maintenance/lib/assessment_security -e '
    policy = "maintenance-policy.json"
    age = JSON.parse(File.read(policy)).fetch("release_evidence_max_age_hours") * 3600
    verifier = Maintenance::AssessmentSelectedArchiveRanges.new(
      ".", policy_sha256: Maintenance.file_sha(policy), max_age_seconds: age)
    puts JSON.pretty_generate(verifier.verify_assessment(".", ARGV.fetch(0)))
  ' "$CAPTURE_REPORT"
```

This scoped recovery uses the existing 128 MiB publication-recovery budget
and leaves the original assessment packet intact.

### Embedded class provenance

The assessment enumerates claims from selected archive bytes and first
compares them against the primary publisher JAR. Canonical comparisons
preserve instructions, frames, signatures, annotations and reflective
parameter metadata. They can disregard source and debug tables. A
relocated resource template is accepted only when the matching resource
sets and bytes agree.

If a retained Maven JAR has aged out, the embedded comparison can refresh
its byte identity with the official SHA-256 sidecar. The proof records both
the retained body receipt and the fresh checksum receipt. A changed checksum
leaves ownership open. If the sidecar is missing, the same provider ledger can
fetch the JAR up to its previously verified size and recheck its exact bytes.
Before that download, the assessor can verify a detached signature from the
exact Maven publication against the retained JAR. The verifier uses the JDK
and pinned OpenPGP libraries from the delegated Gradle distribution. It
requires SHA-256 or stronger and the issuer fingerprint bound by the signature.

For the Netty wrapper, the embedded comparison can retrieve only the ZIP
directory and packaging POM entry under one ETag. It compares those ranges
with the verified wrapper bytes before reading the shade recipe. Successful
ranges and publisher responses are checkpointed in the same provider ledger.
A transient response can pause the assessment and reuse those receipts on
resume. A changed signature, range or member keeps the claim open.
Packet verification replays these checks offline. The packet binds the
revalidated JAR, its retained receipt and the current publisher response to
both phase records and their provider ledger. Keep the packet evidence and the native verifier tools
until the packet has been reviewed.

A bounded follow-up can check a publisher's `nodeps` classifier, a verified
publisher wrapper with an explicit Maven shade recipe, or an exact
selected namespace subset. A nested component in a matching published
classifier also needs its own declared coordinate, version and mapped
namespace in the publisher's packaging metadata. When the publisher
explicitly minimized a dependency, the check compares every selected
class in the mapped namespace and recognizes only empty package markers
in a byte-matched wrapper. Kotlin Gradle plugin literal rewrites require a
matching published module identity and build source for that exact release.
Android Lint's Protobuf and logging bridges compare against independent
publisher inputs for both parts of the packaged namespace. The logging
proof recompiles the published source with the observed class annotations
and disables annotation processing. The assessment also checks advisories
for the additional publisher coordinates. Unexplained changes keep the
claim incomplete.

### Embedded ANTLR in the Gradle settings classpath

Toolchain 0.14.1 selects `databinding-compiler-common-9.3.1.jar` as an opaque
Gradle settings input. Its Maven metadata supplies an ANTLR 4.5.3 advisory
query. The class proof compares all 198 embedded ANTLR runtime classes against
the publisher JAR after applying the observed namespace relocation and the
single relocated reflective class name in `misc/TestRig.class`.

Warm local runs read one ignored `.maintenance/embedded-antlr/` bundle. Place
the exact captured Databinding JAR, the `antlr4-runtime-4.5.3.jar` publisher
body, its unmodified HTTPS acquisition receipt as `publisher-receipt.json`,
and `asm-9.9.jar` and `asm-commons-9.9.jar` from the reviewed Toolchain bundle
in that directory. Retain the publisher receipt at acquisition time. The
assessment checks its URL, exact size, SHA-256, transport and policy age,
rehashes the four JARs, and reruns the comparison with the native
qualification JDK. Both current phase captures must bind the same Databinding
bytes. This replay uses zero provider requests and replaces only the
standalone archive comparison for those exact enclosing bytes.

The security report records the class count and receipt/comparison hashes
under each phase's `embedded_antlr_provenance`. Other archive claims and
advisory collection still run. A missing, changed or stale bundle leaves the
selected ANTLR class provenance incomplete.

The first command prints decision counts, the qualified candidate and the ignored report directory.
Read `summary.md` for decisions and blockers. `report.json` binds source, policy,
candidate patch, provider receipts, applicability, constraints, native results,
security and cleanup. Provider bodies and native logs remain ignored locally or
in artifacts. The verifier checks exact contents and freshness; verification of
an incomplete packet does not make it ready for adoption. Source, patch, policy
or evidence drift requires a fresh assessment before requesting approval.

Exit 0 means the bounded assessment has complete required evidence; exit 2 means
it recorded an incomplete assessment. Exceptions fail the operation. A passing
native build alone never produces an adoption recommendation.

Command evidence retains `classification` beside the actual exit status, duration
and log digest. Explicit Kotlin/test markers and compiler source-location
diagnostics can establish a failed check; dependency inventory words cannot.
In particular, COMPILE scope and an `error_prone` artifact path do not establish
compilation failure. Unsupported diagnostic syntax and unexplained nonzero exits
remain infrastructure/inconclusive, while existing network, prerequisite and
unsupported-target rules retain their precedence. Logs and raw failures remain
visible; classification does not establish dependency causality.

A digest-verified historical log can be reinterpreted as separate replay
evidence. It renews no native execution, provider freshness or approval and never
rewrites the original packet. A baseline failure remains inconclusive, and
candidate infrastructure failure cannot become a semantic regression/rejection.

## What is assessed

The current declared Toolchain, Kotlin exporter, Metro, TCA, Clocks and
Concurrency Extras are read from actual source and Swift locks. GitHub releases
and tags include stable and all recognized prerelease labels. Maven metadata is
cross-checked for the actual Toolchain publication, the three Kotlin tuple
coordinates and both Metro coordinates. Versions without official release
notes, source tags or publication dates remain visible with
explicit gaps; fetch time is never substituted for publication time. Truncated
catalogs cannot mean no updates. Unpublished nightlies and other dependency
families are outside this bounded provider scope.

One age-eligible candidate is fully attempted per run, with provider rotation
recorded in the existing history snapshot. Other versions remain age-blocked,
incomplete or budget-deferred. Candidate preparation changes only owned copies
and preserves reviewed exporter and output guards. The constraints stage binds
the repository's maintenance policy. Renovate ceilings are outside the
assessment and adoption decision. Release age, qualification, advisory review
and exact-packet human approval govern adoption.

Kotlin preparation treats compiler and exporter as one tuple. It reads the exact
`project.yaml` module list, requires captured module-file coverage and an explicit
common `settings.kotlin.version` in every module, and updates those versions
together with `swift-export-embeddable`, `kotlin-native-utils` and
`kotlin-compiler-embeddable` in `tools/swift-export/module.yaml`. YAML scalar spans
preserve unrelated pins and comments; parsed before/after comparison limits the
semantic edits. Every input and output remains hash-bound in the candidate patch.
Inputs are capped at 256 KiB each and 128 modules. Missing/mixed versions,
duplicate keys, aliases, conditional compiler versions, templates, additional
project configuration or unknown compiler-owned dependencies refuse before
native allocation. These unsupported cases need an adapter extension, never a
partial exporter-only fallback. Matching declarations establish no compatibility;
the actual native generation guard and full qualification remain required.

The official commit interval includes source, configuration and documentation.
A bounded exact Git diff replaces truncated/missing GitHub patches. Deterministic
declaration, effect and configuration analysis maps changes to actual Mobi source
and registry replacement/retirement obligations. Symbol matches are possible
consumers, not proof of ownership or behavioral equivalence. Unsupported formats
and opaque runtime binaries remain gaps. Kotlin/Toolchain updates additionally
collect dated official Kotlin Swift-export docs and implementation, the official
sample as supporting guidance, and KT-64572/KT-80305 snapshots. Issue closure or
a release never establishes workaround retirement.

Primary Swift-export guide acquisition selects dated revisions of the official
`JetBrains/kotlin-web-site` repository, then resolves one
`native-swift-export.md` under its English `docs/topics/` tree. It requires a
complete recursive tree, safe unique paths, regular-file modes and matching
commit/tree/path/blob content identities. It never substitutes today's page or
guesses another path when dated evidence is missing or ambiguous. See the
[GitHub tree response and truncation contract](https://docs.github.com/en/rest/git/trees#get-a-tree).

Guide history is pinned to the candidate revision and traversed to a proven
baseline ancestor, rather than filtered only by dates. Each supported modified
guide snapshot is retained, including backdated and change-and-revert cases.
Endpoint and boundary content checks prevent an omitted change from being
credited as unchanged. This uses the official API's path-history model;
unsupported moves, additions/removals/renames, merges, diverged relations,
missing boundaries and truncated commit-file lists stay incomplete. See
[the commit query contract](https://docs.github.com/en/rest/commits/commits#list-commits).
Ancestry comparisons request a subsequent page, which omits first-page file
patches under [GitHub's comparison pagination contract](https://docs.github.com/en/rest/commits/commits#compare-two-commits).
The 512-KiB ancestry-response cap stays unchanged; no larger response retry is used.

The collector examines at most 16 history records. Trees retain the shared
8-MiB response bound and a 100,000-entry cap; commit details/encoded contents are
capped at 512 KiB per response, decoded nonempty guide bodies at 256 KiB each
and 2 MiB total. All acquisitions share the existing request/byte/deadline/cache
budget. More authority requests can defer publication-byte work; no budget,
retry, fallback or schedule is added. Collection reports acquisition separately
from assessment: any intervening guide changes retain
`authority_document_applicability_unproven` until automation relates them to
Mobi's actual code. Sample guidance and issue snapshots cannot replace the
primary guide or establish release inclusion of fixes or workaround retirement.

Java `META-INF/services` configurations and a bounded JVM `.api` dump subset use
complete before/after regular-file text from the existing exact Git transport,
even for small API compare responses. Endpoint files are capped at 256 KiB;
their text counts toward the existing 16-MiB aggregate source budget. Comments,
blank lines and duplicate service names are normalized while order is retained.
API records retain class owners, flags and full JVM descriptors, preserving
overload and field/constructor changes. Qualified reference leads are matched
against authored Mobi sources. Changed service discovery retains an explicit
owner/classloader gap. Unknown syntax, KLib dumps, unfamiliar identifiers,
missing or invalid text, oversized inputs and opaque binaries stay incomplete.

Selected compiler-plugin publication bodies also supply a bounded service
inventory, without additional downloads. The nonexecuting ZIP reader validates
all entry paths before reading root `META-INF/services` descriptors and hashing
same-archive provider class members. UTF-8 comments, duplicate names and order
follow the [Java ServiceLoader specification](https://docs.oracle.com/en/java/javase/25/docs/api/java.base/java/util/ServiceLoader.html).
A provider class can live in another archive; an absent same-archive member is
an unresolved observation, not a loading failure. Member paths/hashes do not
validate class definitions, constructors, assignability or execution. Versioned
metadata resources and module descriptors remain uninterpreted; root member
observations establish no module-based discovery behavior.

The inventory is connected only through unique published-byte matches to
captured compiler plugin inputs and their invocation scopes, separately per
phase. Impact reports compare exact binary provider names with changed source
descriptor contributions, including merged resources. These are membership
leads: identical names do not prove source-to-publication correspondence.
Provider activation, complete classloader coverage, protobuf generated ownership
and the existing service impact/native obligations remain unresolved.

Inspection permits 8 MiB of compressed input, 8,192 entries, 64 descriptors,
2,000 total provider names, 256 KiB per descriptor, 2 MiB per provider member,
8 MiB of aggregate reads and 2 MiB of inventory output. Paths are capped at
1,024 UTF-8 bytes and descriptor lines at 4,096 bytes. One helper runs at a time
for at most ten seconds, within a shared 30-second collection window and the
remaining HTTP deadline. Unsafe/duplicate/encrypted/special entries, nested JARs,
versioned provider-class layouts, unsupported text and overflow credit no partial inventory.
Selected-service interpretation accepts 8 MiB of inputs and emits at most 4 MiB
per phase projection. Impact membership accepts 64 changed descriptors and
512 artifact rows, with 8 MiB per input and 4 MiB of output; overflow gives no
partial membership credit. Inspection gaps preserve independent publication-byte
and advisory results. Raw inventories remain ignored evidence; the summary
reports phase observation states without upgrading adoption readiness.

For changed Metro compatibility-factory registrations, the existing temporary
Git store also reads the related descriptors at both immutable endpoints. Up to
64 descriptors per phase share the original 2,000-file, 16-MiB text, 512-MiB
object-store and 120-second limits. Their union supplies at most 128 exact
binary class names under the supported compatibility namespace. These are
filter leads, without a source-to-publication claim. No broad `create` filter
or version-name inference is allowed.

Only owned assessment native jobs enable narrowly filtered
[JFR MethodTrace](https://docs.oracle.com/en/java/javase/25/docs/api/jdk.jfr/jdk/jfr/package-summary.html)
events. Static/contracts, settings and dependency prerequisites run first.
Both phases use the same filter union and zero threshold. The explicit reviewed
host JDK preflights capabilities and decodes recordings; Toolchain-owned JVMs
retain their own observed binary identities. No runtime is switched to enable
tracing. The profile also records minimal JVM startup identity, parent process
starts and data-loss notifications. Each JVM receives a 2-MiB recording/buffer
budget and 128-frame stack depth; phase monitoring permits 64 recordings,
4 MiB per file and 64 MiB total, checked during execution and before decoding.
Ordinary onboarding and local/hosted native gates receive no trace flags; the
quality tools' JDK 21 pin is unchanged.

After owned JVM shutdown, a repo-owned JDK `RecordingFile` reader decodes one
file at a time with a 128-MiB heap, 30-second per-process and 60-second per-phase
deadline. Limits are 4,096 scanned events per file, 256 method events and 128
retained host-Java process starts per phase, 16 startup records per file,
128 frames per method event and 4 MiB aggregate decoded output. Names are capped
at 512 characters, retained launch commands at 4,096 characters and startup JVM
arguments at 128 Ki characters. Interpreted output retains only the phase-tag
match, PID/start time and relevant host-Java launches, not full JVM arguments.
Missing capabilities, overflow, data loss, corrupt recordings and ambiguous
identities credit no partial execution. Diagnostic startup failures remain
infrastructure outcomes. Failed requested filter leads remain incomplete.

Credit requires the factory return descriptor, supported selector/registrar
frames and a process binding. Every recording must contain one consistent
startup PID/time matching its filename and the phase nonce. Live OS observations
bind PID/UID/start to the retained observation window, allowing shell bootstrap
before exec without accepting a reused PID observed only before JVM startup. A compiler JVM can
finish between polls: its read-only binding instead requires one recorded launch
from an OS-observed parent, the exact reviewed non-setuid host Java executable,
a private argument-file pathname and matching child startup identity/tag. The
child must start within ten seconds of the parent event; one second of event
commit tolerance is allowed. The inferred UID basis is explicit. No arbitrary
command, recursive ancestry, classpath content or artifact origin is inferred.
These supplemental bindings never authorize signaling; existing live resource
ownership and cleanup rules are unchanged.
The adopted Toolchain uses this standard launch path: [Java argument-file execution](https://github.com/JetBrains/kotlin-toolchain/blob/f53674bce744f0b5e9ff235110dcc1d565d2c114/sources/amper-cli/src/org/jetbrains/amper/processes/JavaExec.kt) delegates to [Java ProcessBuilder](https://github.com/JetBrains/kotlin-toolchain/blob/f53674bce744f0b5e9ff235110dcc1d565d2c114/sources/libraries/async-processes/src/org/jetbrains/amper/processes/ProcessRunners.kt).
The result proves a process/phase-scoped method execution attempt; it proves
neither a successful return nor initialized context. Missing events never mean
unused. Matching a recorded binary name to a selected descriptor/member remains
only an artifact-name lead: defining bytes, complete classloader coverage,
service impact and existing native/retirement obligations remain unresolved.
Frozen qualification receipts are preserved; supplemental observations and raw
recording hashes travel in the existing ignored evidence bundle and advisory
receipts. Summaries show compact phase states and attempt counts.

Protobuf schemas also use full hash-bound endpoints. The structural reader
follows the official [proto2](https://protobuf.dev/reference/protobuf/proto2-spec/)
and [proto3](https://protobuf.dev/reference/protobuf/proto3-spec/) references for
a bounded subset: headers/packages before declarations, nested messages/enums,
ordinary/oneof fields and supported scalar options. Records retain field numbers,
types, presence labels, order, options and enum values. Comments/whitespace are
normalized without rewriting string literals. Schema names do not establish
generated Java/Kotlin identities or selected-graph ownership; changed schemas
retain `protobuf_generated_owner_unproven` and the four native checks.

The schema limits are 16,384 tokens, 32 declaration levels, 2,000 records,
128-byte names, 1,024-byte owners and 256 KiB of serialized records per endpoint.
All interpreted source-format results share a 16-MiB output limit. Overflow
receives no partial structural credit. Imports, custom options, editions,
reserved/extension declarations, maps, services, unsupported literals
and unknown syntax remain incomplete. Field-type resolution, generated-code
ownership and wire compatibility are not established by structural parsing.

The exact root `.space/CODEOWNERS` path uses full hash-bound endpoints and a
bounded structural reader informed by the official [Space rule syntax](https://www.jetbrains.com/help/space/code-owners.html#codeowners-file-syntax):
ASCII unquoted path/glob tokens, bare identifiers and double-quoted literal owner
names. Comments and external whitespace are normalized; rule/owner order,
quotation and duplicate occurrences remain. Ordered declarations matter because
Space uses the last matching rule. The reader reports structural changes,
including reordering, without evaluating patterns or resolving user/team identity.
It also retains patterns with no owner tokens as literal empty-owner records,
including their order and duplicate occurrences. The Space documentation
describes one or more owners; this reader does not establish empty-list behavior.
It assigns no exclusion, clearing or approval semantics. Results and findings
explicitly identify `structural_declarations_only`, policy validity
`not_established` and effective routing `not_evaluated`; ownerless semantics are
`not_interpreted` when such records exist. A complete structural comparison
means all records were retained under this bounded model, not that Space will
accept or enforce the policy.
It accepts at most 2,000 rules, 1,024 bytes per pattern, 256 bytes per owner,
64 owners per rule and 1 MiB of normalized records per endpoint, within existing
endpoint, line, transport and aggregate interpretation limits. Escapes, sections,
negation, character classes, malformed tokens and unfamiliar syntax remain
explicitly incomplete, without partial structural credit. Other CODEOWNERS paths
and platform dialects receive no Space parsing credit.

Changed declarations produce `upstream_review_metadata_changed`. Reviewer labels
never become Mobi API matches, runtime effects, artifact ownership or retirement
evidence. Metadata alone adds no native qualification requirement; dependency
qualification for the interval's actual code changes remains unchanged.

Both baseline and candidate run static quality, all maintenance contracts, the
Android/shared tests, iOS PullRequest test plan and both Debug builds. A failed
baseline is inconclusive; only a passing baseline and classified candidate
failure can establish a candidate regression. Infrastructure failures stay
separate. Device/exact-OS-floor, restoration, Shared Home UI and signed delivery
acceptance are separate capabilities.

Security compares fresh OSV records for named module graphs, locked Swift
commits, observed delegated Gradle configurations and embedded Maven claims
bound to downloaded JAR hashes. Both phases' advisory query batches run before
shared finding records are fetched once; archive checksum leads run afterward.
Each receipt reports `advisory_state` independently from its broader provider
state, so checksum-budget exhaustion cannot erase completed advisory coverage.

When both query receipts are complete, the report also compares their exact
OSV query sets and the queries that returned each advisory. It records query
and advisory overlap, individual binding differences, and differing results
for shared queries. A missing phase or an invalid query binding leaves this
comparison incomplete. Selected-input provenance and the full security
comparison continue to govern adoption.
Partial byte/provenance evidence still blocks adoption and keeps the existing
finding-comparison guard conservative.

Downloaded-JAR inspection prioritizes captured compiler/library and plugin file
hints before incidental archives. A retained manifest binds the existing capture
digests; only exact owned cache/home path, SHA-256 and size matches receive
priority. The reader accepts at most 1,536 hints and 32 MiB of manifest text,
under the unchanged 768-archive inspection cap. Matched and remaining pairs each
use deterministic scope/path order. Receipts show unmatched hints and deferred
priority/total JAR counts; overflow and missing inventory entries remain gaps.
Unavailable capture retains bounded incidental inspection with an explicit
incomplete-priority state. Contradictory identities and unsafe or malformed
evidence refuse. Actual archives are still rehashed and symlink/special-file
paths are rejected before metadata reads. Priority allocates coverage only;
embedded Maven metadata remains a claim, complete selected-classpath coverage
remains unproven, and existing independent attribution/native checks remain.

The existing owned Gradle observer and compiler
telemetry reader capture selected plugin paths and artifact identities. Their
selected-byte join preserves configuration, variant and producer identities and
matches archives/plugins by SHA-256 **and** byte size. A unique selected Maven
component is an observed resolver-byte binding, not a published-origin claim.
Ambiguous owners, conflicting embedded claims, opaque/unassigned artifacts and
unmatched compiler plugins remain explicit gaps. Security summaries include
coverage and the derived receipt digest; stored coverage flags are rederived.
Interpretation caps are 32 MiB of input/output text, 4,096 delegated scopes,
8,192 artifact references, 768 archives, 512 plugins and 2,048 invocations.
Overflow credits no partial bindings and makes no additional provider requests.
The resolver-only flag remains false. The separate compiler classpath proof
can establish closure for captured phases from the additional inputs above.
The private observer supports
the delegated Gradle 9.8.0 and 9.8.1 combinations with AGP 9.3.1. The assessment validates
effective Jetifier option coverage and planned, identity and action events with
the same reader as the compatibility report. A bounded disabled result covers
the captured Android Debug builds. Artifact-transform input and output bytes,
parser reachability and advisory decisions require their own evidence. Unsupported
APIs and unrehearsed target scopes remain gaps. Published compiler-plugin
references use scoped executed effective settings as leads,
including the implicit Compose coordinate read from official Toolchain source
at the executed version's immutable Git commit. The narrow source reader
verifies Git blob/body identities; unfamiliar mappings remain incomplete.
After both advisory phases and their finding records, unique configured JARs
are fetched once across phases and matched to selected plugin SHA-256 **and**
byte length per invocation. Conflicting scopes, ambiguous owners, unavailable
or differing bytes, classifiers and unsupported builtins remain incomplete.
This published-byte result is separate from observed delegated-resolver bindings;
it establishes neither transitive plugin graphs nor activation/complete-classpath
coverage. Limits are 1 MiB of settings, 64 KiB of source, 16 unique reference
roots across two phases, 8 MiB per artifact and 32 MiB of aggregate reference
bodies, within the existing HTTP deadline/request/Retry-After policy. References
use the selected supported Maven endpoint without a fallback. Optional archive
checksum leads follow these selected-plugin references.
Explicit compiler inputs are also captured before workspace cleanup: ordered
JVM classpaths, native libraries/bitcode and supported single-path friend/include
inputs retain module, target and argument identity. Executed settings distinguish
Android from JVM; ambiguous targets and unsupported argument forms stay incomplete.
Owned files and deterministic directory contents are fingerprinted with symlink
and mutation checks, including the verified private SDK copy. Historical default
trace records retain their original semantics. New summaries rederive exact
file-byte owner and scanned-archive selection matches; absence of an observed
match does not establish irrelevance. JDK/cache controls are recorded separately,
and implicit libraries, directory/KLib owners and complete target coverage remain
gaps. Live limits are 30 seconds, 256 MiB/file, 512 MiB total and 20,000 filesystem
entries; interpretation caps are 32 MiB, 2,048 calls, 8,192 references and 1,024
unique inputs. Captured bytes are post-build evidence, not a compile-time read
trace. Retained replays use only bound file fingerprints and cannot recreate
cleaned outputs or missing SDK bytes. Published
checksums provide independent reference leads where available. Embedded claims
are not selected classpath or shaded-code attribution. Unassigned archives,
missing owner provenance, unsupported locks, partial provider pages and unknown
severity remain blockers; old scoped risk grants are never transferred. Findings
do not establish exploitability or runtime reachability. A partial provider pair
retains observations on each side but cannot label absent findings as resolved
or introduced.

Selected private task KLibs can carry an observed local Kotlin/Native producer.
The assessor re-derives invocation selections from the bound trace and checks
the exact output path, a single library producer, same trace and target, and
producer completion before every selected consumer. It attaches the post-build
fingerprint and retains the invocation-time byte gap. Publication leads come
from Maven inputs. See the [local KLib evidence](evidence/2026-12-12-local-klib-producers.md).

The ARM64 simulator test executable also carries a scoped implicit stdlib proof.
The pinned compiler observer fingerprints the resolved stdlib directory and
matches stdlib-owned cache binaries against the file lists passed to the actual
Apple linker. It checks every selected cache binary before and after the
successful link and binds the receipt to the exact test-link span and compiler
version. The same receipt fingerprints the resolved simulator platform KLibs
from that distribution and binds each selected cache binary to its owning KLib.
The report retains the source and cache counts, byte totals and inventory
digests. These local proofs add zero provider requests.

For Activity Compose and AndroidX Core, the assessor joins the selected
Toolchain Android app compile coordinates to the exact `classes.jar` arguments
of the Debug main and test compiler spans. Both the local AAR and the
fingerprinted compiler input must match the same verified publisher AAR and
its `classes.jar` member. The Toolchain graph establishes module, platform and
compile scope. It exposes no named resolver variant for this join. The proof
adds no requests beyond the existing publication queue and stays incomplete
when the graph, compiler trace or publication cannot be bound.

For other extracted `classes.jar` and `libs/repackaged.jar` entries, the
assessor derives publication candidates from the recorded Android Debug
classpath. It uses the task's compile graph when that graph selects the
component. When the compile graph has no selection, the corresponding main
or test runtime graph must select the exact coordinate. A conflicting or
ambiguous compile selection stays unresolved.

The compiler task and argument positions come from the captured spans. The
post-build fingerprint must match the same named member in the publisher AAR.
Each compiler-selected member has its own identity and argument positions.
A compile-graph binding requires a matching local enclosing AAR.
A runtime-graph binding also verifies the local AAR when the capture includes
it. The report counts matches by member and graph scope and identifies
matches based on the selected member alone. This reuses the publication queue
without additional provider requests.

For the adopted MapLibre Android SDK 13.3.0, native assessment also observes
Kotlin reading the exact extracted `classes.jar`. The observer hashes the
read-only snapshot it passes to the compiler, then joins the read events to
the app's Debug main and test spans. Both spans and the enclosing AAR must
match the verified publisher receipt. Missing or changed read evidence keeps
MNT-02 open. Successful binding adds verified compiler ownership to the
existing deduplicated MNT-03 MapLibre advisory query.

For other supported AAR members, the observer discovers the extracted member
paths from the Android app compiler classpath. The verifier keeps
`classes.jar` and `libs/repackaged.jar` separate and distinguishes a parsed
archive index from observed class-entry reads. Missing or changed bytes for
one member cannot borrow a sibling's proof. Once all selected members for
an owner match the same publisher receipt, the existing advisory query
records verified compiler ownership once for that coordinate.

The same Android app compiler and graph binding covers the direct
`kotlin-stdlib`, `kotlin-stdlib-jdk7` and `kotlin-stdlib-jdk8` JARs in Debug main
and test. The selected coordinates must match the executed Kotlin version.
The assessor checks the SHA-256 and exact size of each compiler input against
the whole JAR already verified by the publication queue. The report retains
a separate stdlib result so an incomplete JAR proof leaves the AAR proof intact.

Metro `runtime-jvm` and Gson use the same whole-JAR checks in the Android app
Debug main and test spans. Each proof follows the version selected in that
span's Toolchain compile graph. The report records these runtime bindings
separately from the stdlib and AAR bindings, using the existing publication
receipts and provider cap.

The Android app checksum proof covers four AndroidX JARs, two Coroutines
JARs, Kotlinx Serialization Core and MapLibre GeoJSON in the same Debug main
and test spans. A checksum match binds the selected SHA-256 to a publisher
sidecar whose exact URL, response bytes, digest and retrieval time are verified
against the receipt. The selected file size comes from the local capture.
Fresh assessments require the existing publication freshness window. Historical
replay uses the sealed run's clock and preserves the original receipt dates.

For the other standalone Maven JARs on those compiler classpaths, the
assessor derives the candidates from the recorded arguments and requires an
exact component and version match in each task's compile graph. A whole-JAR
receipt verifies SHA-256 and exact length. A fresh publisher sidecar verifies
SHA-256, with the input size supplied by the compiler capture. The report
counts matches by receipt type and preserves any different version selected by
the graph. This proof reuses the existing publication queue.

For Guava 33.7.2 on Toolchain 0.14.1, the module coordinate and artifact file
can differ. `show dependencies` renders the fragment graph. The task resolver
uses the leaf-platform graph and records the files it outputs for compilation.
Guava's published `33.7.2-jre.module` points its Android API and runtime variants
to `../33.7.2-android/guava-33.7.2-android.jar`. The assessor checks the Debug
test resolver output, Android dependency transform input and compiler arguments
in the same trace, then matches the selected JAR's fingerprint to the publisher
receipt. Both displayed test graphs retain the JRE module coordinate. The
exact module-metadata check makes one shared request inside the existing cap
when both phases have the relevant evidence.
[Toolchain graph display](https://github.com/JetBrains/kotlin-toolchain/blob/f53674bce744f0b5e9ff235110dcc1d565d2c114/sources/amper-cli/src/org/jetbrains/amper/cli/commands/show/ShowDependenciesCommand.kt#L128-L150)
· [Task resolver](https://github.com/JetBrains/kotlin-toolchain/blob/f53674bce744f0b5e9ff235110dcc1d565d2c114/sources/amper-cli/src/org/jetbrains/amper/tasks/ResolveExternalDependenciesTask.kt#L67-L89)

The Swift exporter tool's `:swift-export:compileJvm` receipt binds its
fingerprinted compiler arguments to the JVM main compile graph and exact
publisher JARs. The publication queue supplies the whole-JAR receipts and
the phase-specific compiler JAR proof when its retained ranges verify.
The receipt covers this tool compilation and adds zero provider requests.

The exporter runtime report records the ordered `MainKt` launcher classpath,
the JVM runtime graph, and the same-trace producer of the local exporter JAR.
It joins Maven paths to the post-build downloaded artifact inventory and
reuses verified compile receipts where the runtime path and bytes match.
For runtime-only inputs the same assessment client compares the SHA-256 and
exact size of the published JAR, including any classifier selected in the
launcher. It deduplicates addresses across phases, caps this step at ten JARs
and uses the shared request and byte budgets after advisory and compiler
publication checks. For the local JAR, the assessment agent observes the
`MainKt` definition from the launcher JAR and fingerprints the archive
containing those class bytes. The assessor binds the observation to the
same-trace `:swift-export:jarJvm` output and the command-boundary fingerprint.
A cache-hit launch must match a preceding fresh observation in the same phase.
This local check adds zero provider requests.

Selected Android Debug compiler output directories can carry an observed
local producer. The assessor checks the exact task output declaration and
compiler execution in the bound trace, requires an unambiguous producer, and
orders each selected classpath or friend consumer after task completion.
The paired report retains the post-build fingerprint, the invocation-time
byte gap, and the producing and consuming spans. See the
[Android directory producer evidence](evidence/2026-12-13-android-output-directory-producers.md).

The delegated observer fingerprints the selected Android Debug resource JAR
when the exact Gradle task executes and declares the output. The assessor
requires a successful prepare receipt and a matching selected Android app
path, SHA-256 and size. Skipped and ambiguous observations stay unresolved.
This captures local producer correspondence and retains the invocation-time
byte gap. See the [selected Android R.jar evidence](evidence/2026-12-12-selected-android-r-jar.md).

In a passing paired native assessment, the security stage checks the selected
Android 37.0 SDK platform from the same classpath capture used for graph analysis.
Both advisory phases and compiler plugin references run first. The SDK check
then shares one catalog and archive across the phases using the existing
assessment request, byte and deadline limits before the library publication
queue starts. The sealed packet records phase matches, publisher receipts and
the requests and bytes charged to this check. Provider budget refusals and
missing or different captures stay visible. The compiler library report binds
the archive member to the exact selected SDK path, phase capture, SHA-256 and
length. It reports a separate SDK publisher match alongside Maven coverage.
For new native assessments, the compiler-input report also shows whether the
private SDK JAR matched at the endpoints of both Android validation jobs and
how many selected Kotlin spans those windows enclosed. Each job takes at most
two 64 MiB samples with a three-second fingerprint budget per sample. Missing
or changed samples leave this coverage unproven. Retained publisher matches
still apply to their separately validated captures. Exact invocation-time
reads remain unproven.

For a retained report with one passing native baseline/candidate pair, the
targeted Android SDK verifier matches the Android 37.0 platform's selected
classpath JAR and package properties to the stable publisher archive.

```bash
./scripts/dev/dependency_updates.sh verify-android-sdk-platform .maintenance/release-assessments/<run-id>/report.json
```

It binds the retained captures by digest before making at most two HTTPS
requests to Google. The archive is checked against the catalog size and
checksum. The verifier hashes the two ZIP members without extracting them,
compares each phase separately and removes its temporary downloads. A missing
or different publisher revision, absent capture or byte mismatch leaves an
incomplete result. The command operates outside the paired assessment's
provider budget and leaves its freshness, security status and authorization
decisions as recorded. See the
[selected Android SDK platform evidence](evidence/2026-12-12-selected-android-sdk-platform.md).

Compiler library publication verification reuses those captured inputs. The
supported normalized Kotlin Maven-cache layout supplies unverified standard
JAR/AAR/KLib coordinate leads following the
[Maven repository layout](https://maven.apache.org/repositories/layout.html).
Direct JAR/AAR/KLib filenames can carry an explicit classifier of 1–80 ASCII
characters: an alphanumeric or underscore followed by alphanumerics, underscores,
dots or hyphens. The exact classifier is retained in leads and references, and
distinct URLs remain separate through paired collection and queue recovery.
Main-artifact or other-classifier references cannot substitute for the requested
publication. These filenames remain unverified leads until independent bytes
match. Snapshots, unknown layouts, classified extracted folders, other unsupported
members and missing fingerprints remain gaps.
Direct files require independent published SHA-256 correspondence. Captured
`classes.jar` and `libs/repackaged.jar` inputs require their exact member bytes
from a bounded published AAR. Both phases and both member names share the
acquisition. Each member has its own identity or gap. ZIP inspection rejects
duplicate, unsafe, encrypted, special and oversized entries. These bindings
establish publication correspondence. Resolver ownership, shading and runtime
reachability need their own evidence.

Both initial advisory query sets and shared finding records precede publication
requests. Safe coordinate leads are queried conservatively and labeled
unverified; successful publication matches subsequently bind exact inputs to
their phase's query identities and advisory state. A byte match cannot complete
a failed/missing advisory response. Published matches never clear independent
graph/implicit-input gaps, transfer old approval or infer absent inputs unused.
Publications are deduplicated across phases, prioritizing observed unassigned
archive intersections. The standalone collector retains its one-batch API.
Normal assessment automatically advances a durable paired queue through up to
eight batches of 32 publications/32 MiB each. Cumulative publication limits are
256 requests, 128 MiB and ten minutes, bounded additionally by the original
assessment deadline and remaining whole-assessment costs. Checkpoints reserve
request/byte allowances before transport; interruption retains those costs.
Successful responses charge actual bytes; unknown failures retain their full
reservation. Completed bodies are reinterpreted on resume with their original
retrieval times, never trusted from stored success flags. One owned lease prevents
concurrent queue writers. Optional archive leads wait while publications remain.

The ordinary artifact transport cap is 8 MiB, and checksum responses are
capped at 4 KiB. When both phases agree on the captured MapLibre Android SDK
13.3.0 archive and its selected `classes.jar`, the queue can request that exact
AAR on the configured Maven endpoint. It reserves the captured whole-archive
length under an 18 MiB ceiling and checks the archive SHA-256 and length before
inspecting the member. An unconfirmed attempt keeps its request and byte
reservation. The [paired MapLibre evidence](evidence/2026-12-16-maplibre-aar.md)
records the match.

The delegated Android Debug build also observes the exact MapLibre AAR input to
AGP's `ExtractAarTransform` on Gradle 9.8.0 and 9.8.1. The transform identity binds the
input to its immutable workspace. The producer checks Gradle's output record,
joins the exact JNI directory declared by the app native merge, and compares
the ARM64 library's SHA-256 and length before and after the task. The AAR member
and the native merge's declared output must match those bytes. The assessment
also checks the input against the same build's selected runtime AAR.
Missing or contradictory evidence remains an explicit gap. This check is scoped
to one selected ABI and requires zero additional provider requests.

The [adopted transform rehearsal](evidence/2026-12-27-android-transform-coverage.md)
runs a controlled AAR transform with the pinned Gradle 9.8.1 distribution.
It checks the Gradle work result, transform identity and an independent
action witness. A warm `UP-TO-DATE` result must identify the cold run's exact
origin and reuse the verified workspace bytes. Missing or contradictory
events leave coverage incomplete.

Recompute its packet from the ignored evidence directory with the repo CLI.
The retained report is included when the packet uses its Android Debug evidence.

```bash
./scripts/dev/dependency_updates.sh rehearse-android-transforms --verify EVIDENCE_DIR RETAINED_REPORT_JSON
```

The [verified Maven-cache rehearsal](evidence/2026-12-27-android-maven-cache-reuse.md)
completed fresh Android Debug and bound the MapLibre ARM64 transform on the
adopted tuple. Stage the verified seed and generated local checksum sidecars
with the cache directory owned by the disposable run.

```bash
python3 scripts/maintenance/seed_toolchain_maven_cache.py RETAINED_MANIFEST DONOR_DIR DISPOSABLE_CACHE
./scripts/dev/dependency_updates.sh rehearse-android-maven-reuse --verify EVIDENCE_DIR
```

The seed command checks each artifact and metadata file against its retained
size and SHA-256 before publishing the disposable cache directory. It derives
the Toolchain SHA-512 sidecars from those checked bytes. The packet verifier
rechecks the seed, attempt counters and fresh APK and transform identities
without provider access. The private evidence includes the verifier inputs and
the loopback mirror's single cumulative ledger.

The historical Kotlin 2.5.0-RC to 2.5.0 assessment can reuse that Maven cache
with Toolchain 0.14.1.

```bash
./scripts/dev/dependency_updates.sh assess-releases \
  --kotlin-pair-from RETAINED_KOTLIN_REPORT_JSON \
  --kotlin-publications-from RETAINED_PUBLICATION_REPORT_JSON \
  --maven-cache-from VERIFIED_ANDROID_MAVEN_REPORT_JSON
./scripts/dev/dependency_updates.sh resume-release-assessment RUN_ID
```

Keep the seed report, manifest, receipt and cache together in their recorded
directory layout until qualification finishes. The assessment checks the
retained artifact and checksum bytes on start and again before resume. Each
phase records the seed it staged in its own CLI and delegated build caches.
Resume can reuse a finished baseline's receipt after it verifies the donor
again. The assessment's 384-request and 256 MiB limits cover provider evidence.
Selected publication checks and advisory responses still follow their own
freshness rules. Cache entries only support local dependency resolution.
The [historical Maven cache replay](evidence/2026-12-27-kotlin-maven-cache-resume.md)
records the paired checks, resume refusal and remaining security evidence.

For a repeat of that exact Kotlin pair, pass the preceding packet to
`--kotlin-publications-from`. The current assessment can reuse fresh,
digest-checked Kotlin and Gradle compiler ranges, Android SDK and Maven
publisher responses, and exact OSV and Swift commit responses from the
named packet or its retained response sources. The recorded acquisition
times govern freshness. The current native captures, selected bytes and advisory
queries still determine which responses it can use. Missing, stale or
changed responses leave the current run responsible for acquisition under
its original provider limits.

For the Toolchain 0.14.1 bootstrap members, stage the reviewed attribution
at `.maintenance/toolchain-owner-evidence/<distribution-sha256>/attribution.json`.
The digest in the repo's [Toolchain dependency receipt](evidence/2026-11-21-toolchain-0141-dependencies.json)
binds those bytes. The assessor matches the attributed member identities
against the archives selected in each new native phase.
The [provider budget replay](evidence/2026-12-27-kotlin-provider-budget-replay.md)
records a complete historical run with the reviewed attribution staged.

For the exact ICU4J 79.1 JAR, the queue still checks the SHA-256 sidecar first.
When the usual fallback conditions apply and both phases agree on the captured
whole-file identity, it can reserve up to the captured size under the
15,257,985-byte ceiling. One artifact response must match both the length and
SHA-256 before the queue binds either phase. The same shared budgets and
interruption accounting apply. See the [paired ICU4J evidence](evidence/2026-12-17-icu4j-jar.md).

The Swift exporter fallback admits the exact 2.5.0-RC baseline and 2.5.0
candidate primary JARs when the captured pair selects those publications
in their corresponding phases. The queue checks each sidecar first and
can make one capture-sized fallback request for each publication. Each
download must match the captured SHA-256 and length before it can bind
the corresponding phase. The [Swift exporter evidence](evidence/2026-12-17-swift-exporter-jars.md)
records the separate receipts and their cost under the existing limits.

The two Kotlin compiler JARs exceed one publication batch. The scoped local
verifier reads only the captured 2.5.0-RC and 2.5.0 publications, using the
configured registry recorded in the source packet. It checks each partial
response's exact interval and total size and pins subsequent reads to the
first strong ETag. It streams the complete SHA-256 and records separate
phase receipts. The proof uses the existing response, batch, request, byte
and time ceilings. It leaves the original assessment packet and its freshness
intact. See the [compiler range evidence](evidence/2026-12-17-kotlin-compiler-jar-ranges.md).

With the pinned Ruby and the retained packet's Maven endpoint selected, invoke
the scoped verifier from the checkout containing the verification code.
`CAPTURE_ROOT` is the checkout that owns the report and `CAPTURE_REPORT` is
the report path relative to that checkout.

```bash
mkdir -p .maintenance/compiler-jar-ranges
ruby -r ./scripts/maintenance/lib/assessment_publication_queue -e '
  report = Maintenance::AssessmentPublicationQueue.verify_compiler_jar_ranges(
    ARGV.fetch(0), ARGV.fetch(1), output: ARGV.fetch(2))
  puts JSON.pretty_generate(report)
  exit(report.fetch("state") == "compiler_jars_verified" ? 0 : 2)
' "$CAPTURE_ROOT" "$CAPTURE_REPORT" .maintenance/compiler-jar-ranges
```

The older optional archive checksum collector uses this same 4-KiB transport
limit, including failed-request reservations. Its 32-claim limit and explicit
missing/oversized evidence states remain in force.
Within one paired collection, repeated checksum 404s reuse the original matching
GET failure receipt. Each affected row stays incomplete and retains that receipt
and timestamp in `provider_failure`. The table is bounded by the phase claim
limits and is discarded after collection. Non-404 failures are not cached;
successful sidecars still compare each phase's own artifact bytes. Later
collections retry missing URLs. This does not renew prior advisory evidence.
The publication queue can replace a missing/invalid sidecar with artifact bytes
from the same configured registry. The response cap is the largest selected
whole-file size across both phases that fits within 8 MiB. If every selected
whole file exceeds 8 MiB, the sidecar remains eligible and a failed sidecar
lookup leaves an explicit gap without reserving the artifact request. Each
direct match requires the phase's own SHA-256 and size. AAR member checks start
with the full archive cap. If the aggregate byte limit refuses it, the largest captured whole
AAR size for that publication can bound one smaller attempt. An oversized
response remains unverified and retains its smaller-cap refusal and charge.
A capture of only the extracted member supplies no archive size. When the queue
cannot admit a reservation, that publication stays pending and later requests
can use the remaining bytes. The paired summary counts those deferrals. Throttling,
deadlines and other quota pauses trigger no endpoint fallback or immediate retry.
Retry-After state survives restart. AAR inspection has a 10-second
process deadline, 4,096 entries and an 8-MiB member cap. Parsing and results retain
the 32-MiB bound. Unsupported or deferred publications stay explicitly incomplete.
Compact security summaries include verified input/archive coverage and receipt
digests; raw references and invocation bindings remain ignored evidence.

## Bounds and existing weekly caller

The existing Monday 05:23 UTC workflow and manual dispatch call this command;
there is no second schedule or required AI/private service. It retains its
read-only token, same-branch history and 90-day artifact policy. History lookup
checks the latest 20 completed runs on the branch and selects the newest with
an available state artifact. Restore still validates the snapshot digest, age
and exact assessment scope. History from the older evaluator resets because
the assessment scope changed. A compact summary goes to the Actions summary.
Incomplete assessment exits remain visible.

The scheduled queue includes a separate MNT-01 check for the adopted Metro
compiler, even on runs with no selected candidate. It binds the release tag
and commit to the compiler coordinate and digest declared by Maven, then checks
the release assets and exact-commit build records for publisher evidence. The
provenance gap stays open when those sources lack a verified commit-to-JAR
binding. A provider failure appears as an incomplete check. The watch restores
fresh receipts from its sealed snapshot, refreshes evidence after the policy
window, and charges requests to the same assessment ledger.

Each checkout permits one leased assessment at a time, with concurrency one,
a 45-minute assessment deadline, a
25-minute per-phase check cap, 384 logical official acquisitions (HTTP requests or Git tag inventories) and 256 MiB of charged
response bodies, four 100-row release API pages per
catalog, 4,000 versions per Maven metadata response, 8 MiB per HTTP body and a fresh URL/payload cache that lasts only that
run, with only identity-bound publication recovery across interruption. Standalone
HTTP callers retain their 128-request default. Exact source transport has 120 seconds, 512 MiB storage, 2,000 files and
16 MiB total patch text. Archive inspection and reference requests have separate
bounded counts. Evidence export caps at 256 MiB and excludes workspaces/caches.

Qualification requires 14 GiB available before allocating one phase.
Test and Debug jobs share Swift package checkouts only within that phase;
their DerivedData directories remain separate, and baseline/candidate phases
never share those checkouts. Normal and explicit cold-validation behavior stays
unchanged.

Successful phase workspaces are deleted only after managed processes/resources are stopped,
before the next phase; logs and hashes survive. Failed workspaces remain under
the existing ownership/recovery protocol until final explicit runner cleanup.
This reduces simultaneous disk use without weakening source/resource checks.
Host SDK/tools/system caches and simulator runtimes remain outside the disposable
cache boundary. Raw provider logs and inventories do not belong in source commits.

## Official tag inventory coverage

The assessment collects an official HTTPS Git tag advertisement through the
existing isolated Git launcher. An empty repo with no templates is initialized
and addressed explicitly, preventing parent-checkout configuration inheritance
even when temporary storage is nested in another checkout. This replaces the four-page tag API walk; the
release API still has its separate four-page bound. Each repository inventory
costs one logical acquisition in the shared 384-acquisition budget, with at most
30 seconds, 8 MiB stdout/stderr per file and 150,000 advertised records. Git's
HTTPS negotiation can involve multiple protocol requests within that one session;
there are no retries, redirects, object downloads or credential forwarding.
The shared byte allowance reserves 8 MiB before acquisition and charges actual
retained stdout on success; failed reservations remain charged. Temporary stores
are removed before native qualification. Existing concurrency and total deadlines
apply; no alternate provider is substituted on failure.

Raw advertisements stay in ignored digest-bound evidence. Packets expose counts
for unique tags, annotated tags, recognized historical/newer versions and unknown
names. Annotated tag objects and peeled targets remain separate; candidate commit
identity still comes from the official commit resolver. Inventory completeness
establishes acquisition coverage. Publication dates and notes come from
official release evidence.

Kotlin discovers published stable and prerelease versions from the bounded
GitHub release pages and exact versions in the three selected Maven listings.
The advertisement corroborates source. Standalone tags and optional dev builds
remain visible with diagnostic counts. A missing, conflicting or unreadable
publication inside the selected version interval blocks upstream assessment.
A newer unresolved version can still affect selection unless its exact
publication date places it below the policy age floor. Incomplete primary
listings, unreadable records that cannot be ordered and baseline identity
gaps remain blocking. The started Kotlin candidate records this evidence
under its upstream publication coverage.

Protocol references: [Git ls-remote](https://git-scm.com/docs/git-ls-remote) and
[GitHub releases API](https://docs.github.com/en/rest/releases/releases#list-releases).

## Historical release-name interpretation

Kotlin naming interpretation reuses collected official release metadata and the
complete raw tag advertisement. It adds no provider request or schedule. Input
stays bounded to 400 published records and at most four naming-proof records;
tag, byte, time and shared acquisition limits remain unchanged.

The `build-` family needs at least two independent official published tag/title
version correspondences with distinct numeric cores older than the selected
baseline. IDs, official URLs, valid publication timestamps, full record hashes,
exact baseline/core and interpreter hash bind the evidence. These records
corroborate a naming inference; they do not prove canonical artifact identity.
Short historical two-component/milestone names need exact tag/title token
agreement under the supported case/separator forms and a strictly older
major/minor namespace. An omitted patch is not used to order a short name within
the selected major/minor namespace. Missing ordinals are never
invented. Inconsistent duplicate identities or conflicting numeric cores remain
unresolved; arbitrary milestone/codename/source tag families are not waived.

Only strictly older numeric cores receive inferred historical classification.
Same-core prereleases stay blocked even if the existing comparator orders their
labels before RC. Same/newer inferred build names remain in the diagnostic
`blocked_build_group` with membership bound to the retained advertisement.
Its `per_version_assessment_complete` flag describes individual build-tag
coverage. Candidate qualification requires an official publication and its
own source evidence. Each tag is assigned exactly once in the inventory,
and the accounting must balance before Maven acquisition.

A separate historical-namespace rule reuses that bound Kotlin naming model and
the same complete advertisement. Supported bounded numeric-root variants under
`build-`, `v`, milestone/beta/RC/IDE-era prefixes or matching numeric directory
prefixes require a major/minor namespace strictly older than baseline. A prefix
containing its own numeric namespace must agree with the body. Omitted patches
and ordinals are never invented or compared as release versions.

Each inferred alias must share its exact advertised target with recognized
canonical/build-version witnesses, and every witness at that target must agree
on the namespace. Peeled targets are compared when present; annotation objects
remain retained separately. Conflicting namespaces/targets, unsupported names, insufficient publication
corroboration and same/newer namespaces remain blocked. Arbitrary codenames are
not waived.
An unresolved publication vetoes every inferred alias at its advertised target,
even if another recognized version name looks consistent.

Witness groups are computed once within existing record/byte/time bounds. The
packet adds historical-source-alias counts, full classification/witness hashes,
repository/baseline/inventory/interpreter bindings and at most four examples per
summary list. Raw membership remains in ignored evidence. This adds no provider
request and grants only historical namespace naming evidence: it supplies no
publication dates/notes, canonical commit/artifact identity, candidate release,
compatibility, adoption or retirement authority. Inferred aliases are never added
to canonical source-binding groups. Existing tag accounting remains exact.

Exact published historical short-name correspondences can additionally supply
major/minor target witnesses. Their publication-record hash, short-name proof
hash and `published_short_namespace` kind remain explicit; the witness emits no
invented full version. This does not promote the short name into canonical
publication/source binding.

The catalog can account for a short historical prerelease when the exact
official title and tag agree on the older namespace and prerelease family
and one label omits an ordinal. Its exact advertised target must carry a
numbered build in the same family. Duplicate observations, contradictory
witnesses, incomplete listings and unknown targets preserve the blocker.
The catalog retains at most four examples and the input and membership
digests. The proof adds no provider reads and preserves the existing veto
for inferring other aliases at the same target. Candidate selection and
canonical source binding still require their own evidence.

The catalog also recognizes two reviewed early prereleases with non-version
labels. A complete official listing, matching prerelease ID and date, a later
valid baseline publication, the exact advertised source object and the
independently resolved commit are required. The exact lookups share the
existing request budget. Moved, ambiguous or unavailable evidence keeps the
record unreadable. A match grants historical accounting only. See the
[early publication evidence](evidence/2026-12-12-early-kotlin-publications.md).

A separate bounded layer calibrates eight declared historical grammars: short
build labels; milestone/dotted IDE, beta/qualified IDE, milestone/qualified IDE,
RC/qualified IDE, numeric-directory IDE, short-milestone IDE and IDEA-prefix forms.
Each model is scoped to one grammar and exact older major/minor namespace and
requires direct proofs at two distinct advertised targets. Multiple aliases or
annotations of one peeled/direct target count once. Examples are selected from
distinct targets, with full proof and membership hashes retained.

At most 16 eligible models and the existing four examples per list are emitted;
model overflow refuses all family credit and records an explicit catalog gap.
Unsupported grammars, unproven namespaces, current/newer namespaces, known-target
namespace conflicts and unresolved-publication targets remain blocked. Family
inference cannot override stronger direct evidence. Models bind repository,
baseline, inventory, underlying source-alias evidence and both interpreters.

Direct-target and family classifications are disjoint historical accounting
buckets. The new layer adds no provider request, schedule, scope expansion or
readiness exception. It grants naming inference only, with no canonical release,
artifact/commit, compatibility, adoption or retirement authority. Packet bounds
and compact JSON retain limits, model/proof hashes and complete membership hashes;
raw inventories and detailed replay outputs remain ignored.

When complete official publication pages are available, a numbered Kotlin
`build-<version>[-release]-<number>` tag can corroborate an already published
source. The full stable, Beta or RC version spelling must match a canonical
publication with an exact title, date and notes. Both tags must advertise the
same peeled or direct object. Canonical alias conflicts, other canonical
versions at the same target and unresolved publications veto correspondence.

The inventory counts these aliases separately from canonical and historical
tags and from unbound build leads. It retains the full membership digest,
publication and source proof digests, and at most four examples. These entries
carry shared advertised source evidence only. The canonical publication is
still the entry used for candidate and interval selection, and its independent
commit check remains required. The join uses existing catalog acquisitions.

Kotlin checks the exact Maven version spelling for the exporter, native
utilities and compiler artifacts it prepares together. A listing from any of
these coordinates can add a version lead. A coordinated candidate needs all
three exact listings before native qualification. Missing, malformed and
capped metadata preserve available sibling evidence and explicit gaps.

The blocked build group additionally reports exact GitHub release tag and Maven
version listing counts. An absence applies only to the complete checked sources,
while uncollected or truncated sources leave coverage unavailable. The report
binds these counts to the captured inventory, source digests and complete
membership hash. Listing evidence alone keeps the existing source binding gap.

The unbound group also checks the JetBrains dev registry for the three Swift
export coordinates and the bootstrap compiler listing. These scopes come
from the [upstream Swift export README](https://github.com/JetBrains/kotlin/blob/master/docs/swift-export/README.md)
and [Kotlin repository README](https://github.com/JetBrains/kotlin/blob/master/ReadMe.md#using--dev-versions).
Four listing reads use the exact case-sensitive version spelling from each
build tag. The packet binds the results to the inventory and the listing
digests. A missing or malformed listing leaves unmatched coverage unavailable.
Absence from all four listings describes those scopes at capture time.

The assessor reads one versioned POM for each of up to three listed leads.
When complete listings exceed three leads, one slot goes to the newest exact
dev version listed for both Kotlin/Native utility and Swift exporter. It
runs first and uses the same checkout and byte checks. The rotating slots
exclude that version and advance the cursor independently. A superseded
priority version returns to rotation while it is listed. When all leads fit,
the listings are incomplete or no exact pair qualifies, ordinary rotation
uses the full window.

Without a cursor, rotation starts from the newest remaining lead. A restored
snapshot resumes at the next lower listed version and wraps as needed.
The cursor works across listing changes, including when its prior version
disappears. Incomplete listings hold the cursor. A provider limit during
POM acquisition holds progression before that slot, while an ordinary
provider failure stays visible and can be retried on the next pass.
Local, scheduled and focused runs use their existing history scopes.
The packet records the previous and next cursor and this run's deferred
count. Every selected probe uses current evidence.

A source claim requires the exact coordinate, the official SCM repository,
and an immutable revision that matches both the advertised target and the
independently resolved exact tag. Exact dev POM paths may use one signed
delivery hop. Both hops count toward the existing budget and receipts omit
the signed query. The unbound group stays blocked
for canonical publication and byte provenance, including when a descriptor
corroborates source. The build-channel registry is evidence only and supplies
no dependency resolver input.

A dev POM with exact coordinates and the official SCM repository can
trigger a separate checkout check when it lacks an immutable revision. The
assessor first verifies the exact Git tag against the retained advertisement.
It then queries the public Kotlin compiler and Maven-artifact TeamCity
configuration for the exact build number. The query checks up to 5,000
records and returns at most two rows. A single successful finished
non-personal build with one matching Git revision corroborates the build
checkout. Missing or ambiguous records leave that stage incomplete and
preserve any verified Git target. No TeamCity credentials are needed. See
the [Kotlin project README](https://github.com/JetBrains/kotlin#kotlin-programming-language)
and [TeamCity build details](https://www.jetbrains.com/help/teamcity/rest/get-build-details.html).

If the dev registry also lists the exact Kotlin/Native utility version,
the assessor can bind that JAR to the corroborated checkout. It requires the
exact TeamCity archive-member name, path and size before reading the member
and the registry JAR. Both copies must be complete within the 1 MiB cap and
match on SHA-256. Only the exact versioned JAR can use the scoped registry
redirect. The enclosing Maven archive stays outside the download path. See
the [TeamCity artifact API](https://www.jetbrains.com/help/teamcity/rest/manage-finished-builds.html).

After the utility checks, the assessor samples the first corroborated checkout
in the current window with an exact `swift-export-embeddable` dev listing.
It checks the named TeamCity member and the published exporter JAR using the
same metadata and full SHA-256 comparison. Only these exact exporter content
routes can use up to 12 MiB per copy. The existing signed registry hop uses the
same exact path and size limit. Each read still shares the assessment's
aggregate request, byte and time limits.

The guest API can return empty member names with HTTP 200. The assessor
records that shape as unavailable member metadata and reads metadata for
the exact enclosing `maven.zip` on the same build. It records an observed
archive, unavailable archive metadata, or an incomplete diagnostic.
Conflicting member names, malformed shapes and HTTP failures stay distinct.
The diagnostic grants no byte or publication evidence and establishes no
cause for unavailability. Its 16 KiB, ten-second read fits within the existing
binding limit because the two JAR reads require valid member metadata.

The assessor also checks one `kotlin-compiler-embeddable` JAR when the priority
build has both companion byte matches and the exact compiler dev listing.
Only the exact compiler JAR content routes allow up to 56 MiB per copy and
twenty seconds per read. The sampler uses the existing metadata and size
guards, the checked signed registry hop and the same aggregate provider limits.
Missing prerequisites and unsupported responses leave the compiler check
incomplete.

The combined build-channel check uses at most 36 physical requests, including
up to four each for one exporter and one compiler sample. The compiler sample
runs after selected-candidate evidence collection. It checks the remaining
request and time budget before fetching metadata, then checks whether both
declared JAR bodies fit before downloading either. The normal transport
accounts for any redirect. Insufficient capacity leaves an explicit reason
in the sample. Each match covers one named coordinate and version. Wider
artifact coverage and canonical release binding remain open.

Replay exact Kotlin dev byte matches from an owned retained assessment packet:

```bash
./scripts/dev/dependency_updates.sh verify-kotlin-dev-artifacts .maintenance/release-assessments/<run-id>/report.json
```

Use the original `report.json` and sibling `evidence/` directory, even from a
later checkout. The command checks the sealed packet and replays its captured
tag, checkout, dev listing, member metadata and JAR receipts offline. It returns
only reproduced positive claims, their original assessment identity and the
count of unverified checks. A packet with zero original byte matches reports
incomplete. Missing or inconsistent proof inputs fail verification. Historical
replay renews no freshness and grants no adoption or retirement authority.
Use `verify-release-assessment` for current-source and assessment verification.

Selected Maven-coordinate checks, actual-code and security/provenance stages and
meaningful native qualification retain their existing roles. Canonical published
releases additionally require the source binding below. Unknown metadata keeps
the assessment prerequisite open; manual new-release assessment, adoption and
retirement rules are unchanged.

## Toolchain catalog recovery

The Toolchain catalog can attempt up to four incomplete version leads from the
exact JetBrains Maven listing. It prioritizes canonical advertised tags, then
the newest versions within each evidence path. It records each attempt and
the deferred count. All calls use the shared provider budget.

For an exact advertised tag, the release endpoint must supply the same tag,
notes, a valid publication date and a record that agrees with the complete
captured release pages. The independently
resolved tag must agree with the captured advertisement before recovery. The
existing qualification and approval checks still apply.

For other Maven-only leads, the exact version's POM must declare the expected
coordinate and an immutable SCM object for the official Toolchain repository.
An independently resolved object corroborates that revision claim only. It
provides no release tag, date, notes or artifact byte identity. Missing or
conflicting evidence preserves the original catalog gaps.

Maven-only Toolchain development builds use the versioned build-info companion
source archive. The assessor reads the bounded generated \`AmperBuild.kt\` member
in memory, requires its Maven version to match exactly and corroborates the
full Git revision with the official commit resolver. This observes the
companion's source claim. It cannot bind the Toolchain distribution or supply
release notes, a publication timestamp or a canonical tag. The implementation
is grounded in the [adopted Toolchain generator](https://github.com/JetBrains/kotlin-toolchain/blob/f53674bce744f0b5e9ff235110dcc1d565d2c114/build-sources/generate-build-properties/src/generateBuildProperties.kt).

The artifact path accepts one HTTPS redirect to the exact corresponding
JetBrains Maven delivery object. Both network calls count toward the shared
limit and use the original deadline. The report retains the original registry
URL, artifact digest and query-free redirect details. Unproven redirects,
unreadable archives and mismatched versions or revisions stay incomplete.

After the revision batch, one corroborated dev lead can receive a separate
distribution checksum observation. Both versioned wrappers must declare the
exact version and the same SHA-256 as the exact archive checksum sidecar.
Assessment patch preparation shares the wrapper pin parser. It reads the
declarations as data and rejects missing, ambiguous or conflicting pins.

The same exact-path delivery rule covers the two wrapper artifacts. The sidecar
is read from the registry URL under a 4 KiB cap. This adds at most five provider
requests to the shared budget. Agreement records an expected checksum and its
provenance. Measuring the full archive and binding it to source remain separate.

## Release source identity

The baseline and each canonical release retain their exact published tag,
official URL/release ID, full publication-record hash and publication timestamp.
Inconsistent duplicate records, reused IDs and conflicting canonical publication
aliases stay incomplete. Repeated identical records can be deduplicated.
Historical naming inference supplies no canonical publication identity.

The exact published tag must occur in the captured advertisement. A canonical
version alias cannot replace it or borrow its notes/date. Version aliases use the
existing comparator's normalized case/numeric semantics; all must reference the
same object after optional peeling. Each binding retains at most 16 aliases,
their full count/membership digest, the original tag object, optional peeled
object, repository, version, inventory digest and interpreter hash. Missing tags,
conflicts and overflow stay incomplete. Groups are indexed and hashed once from
the bounded inventory. Raw membership remains ignored evidence.

An `advertised` binding does not yet prove a commit: annotated tags can peel to
other object types. Before comparing source, the existing independent GitHub
commit requests resolve explicit `refs/tags/<tag>` references and must agree with the
advertised object or peeled target. Both endpoints must share the same inventory
digest and match their repository/tag/deriver bindings. Missing, changed or
cross-bound evidence refuses before source comparison; a moved tag cannot be
recovered by silently selecting a different identity.

Only agreement produces `verified_against_advertisement`. The API comparison must
identify both verified endpoints and the expected merge base. Incomplete or
mismatched comparisons may use the existing bounded exact Git fallback with those
immutable commits; successful fallback endpoints must agree, and identity proof
survives fallback success or failure. The unpaginated API response supplies at
most 250 commits; its documented last commit must match the candidate. Missing,
inconsistent or ambiguous summaries fall back to Git. An identical comparison
requires equal endpoints, zero commits and no changed files.
Acquisition count, byte/deadline limits and
concurrency remain unchanged. No publication age, artifact/source equivalence,
future tag immutability or workaround retirement follows from snapshot agreement.
Same/newer inferred build-publication leads remain blocked.

Protocol references: [Git tag advertisements and peeling](https://git-scm.com/docs/git-ls-remote)
and [GitHub commit references and comparison](https://docs.github.com/en/rest/commits/commits).
