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
complete. The generic adoption handoff is explicitly `not_implemented`.

This is a view of existing evidence, not a new assessment or approval gate. It
adds no providers, jobs, schedule, completion percentage or authorization. The
existing assessment recommendation and prerequisite state are unchanged. The
matrix is included before sealing the new packet digest; retained older packets
are not rewritten or made fresh by a reporting replay.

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

To qualify one component through the same full pipeline, use—for example—
`./scripts/dev/dependency_updates.sh assess-releases --component kotlin`.
Supported names are `kotlin`, `toolchain`, `metro`, `tca`, `clocks` and
`concurrency_extras`. This selects a component, not a version: official catalog
collection, newest eligible lead selection, age gates, one-candidate limit,
request/byte/time limits and baseline/candidate qualification remain in force.
Other components stay visible with explicit deferrals. Focused runs bind the
component into their scope and use `release-assessment-<component>-state.json`
under `.maintenance/`; they neither consume nor advance default rotation history.
No flag changes the scheduled invocation or authorizes adoption.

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
The complete selected classpath flag remains false. The private observer supports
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
read-only token, same-branch history and 90-day artifact policy. History from the
older evaluator resets because the assessment scope changed. A compact summary
goes to the Actions summary; incomplete assessment exits remain visible.
Configured local app automations were also checked; none targets Mobi.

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
