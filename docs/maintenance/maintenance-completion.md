# Maintenance workflow completion

This is the finite completion contract for the currently declared release-assessment
scope. The [backlog](backlog.md) retains the implementation history and later app
work. Four milestones define completion. Input-match counts measure one subset.

The scope is the existing six families: Toolchain, Kotlin/exporter, Metro, TCA,
Clocks and Concurrency Extras, with stable and all published prerelease versions.
Unpublished nightlies and additional families remain explicitly outside that
provider scope. One bounded candidate is qualified per run; other version
outcomes remain visible. Expanding scope requires an explicit implementation and
qualification change, not a silent completeness claim.

Use active app, build, CI, and delivery consumers to decide which dependencies
need qualification. Inventory can include other declarations, such as the
Dockerfile base image. Revisit its qualification if a consumer is identified.
The retained Renovate comparison is historical inventory evidence. Completion
depends on the assessment and approval milestones below. Retiring the hosted
bot or removing its repository tooling requires a separate maintainer decision.

A focused `assess-releases --component NAME` run collects only the named
family's catalog and assessment. It uses the same provider limits and cannot
close the all-family prerequisite. The scheduled rotation covers the six
assessment families.

Each new `assess-releases` packet includes an informational `completion` index,
sealed by the existing packet digest and rendered in `summary.md`. It records the
original source/Git/policy/run identity, exact candidate scope, four stable IDs,
supporting stage states, blocker paths and human decisions. It performs no extra
provider requests or native jobs. The existing assessment decision, prerequisite
gate and packet verifier remain authoritative. Older packets are unchanged.

## MNT-01

**Official release and interval evidence.** Close required catalog/publication
identity gaps using official evidence: stable and prerelease publication records,
notes, dates, source tags/commits, complete bounded interval changes and dated
primary documentation. For Swift export retain official Kotlin docs/implementation,
the supporting official sample and required YouTrack issues. Missing, truncated
or ambiguous evidence for publications in scope remains blocking. A parent
issue or release cannot establish retirement.

For Toolchain release notes, the required interval starts immediately
after the installed baseline and ends at the selected candidate, inclusive.
Every published release within those bounds needs exact publisher notes.
The catalog keeps notes gaps visible for other versions. The installed
baseline still requires publication and source identity, and other upstream
eligibility and evidence rules remain in force.

Toolchain's numbered Maven-only development builds stay visible in the
catalog. A prerelease candidate requires a canonical publisher record
that declares its channel and binds to an advertised tag. Missing,
ambiguous and conflicting publication evidence remains blocking.

Acceptance: source-bound catalog and interval/authority results satisfy the
existing required stage, with positive and refusal controls for missing, moved,
ambiguous, stale and overflowing evidence. Demonstrate a fresh end-to-end
candidate result; no manual release investigation substitutes for automation.

Next cohesive increment: resolve catalog/publication identity blockers in the
retained official evidence model, then run the full automation. Do not fetch or
interpret candidate evidence manually while the prerequisite is open.

The [official six-catalog rotation](evidence/2026-12-28-official-six-catalog-rotation.md)
acquires fresh release pages, scoped Git refs and applicable Maven listings
for the declared pins and previously reviewed controls. All six adopted pins
bound. The Toolchain development build remained Maven-only. Offline resume
reused the captured ledger and preserved the reported gap. The mode
stops before candidate qualification.

The January 1 catalog refresh on main at `7602066` bound publisher releases,
notes and resolved tags for Toolchain 0.14.1, Kotlin 2.5.0, Metro 1.5.0,
TCA 1.27.1, Clocks 1.1.1 and Concurrency Extras 1.4.3.
Applicable Maven listings included each pin. The sole recorded catalog gap
was the historical Toolchain 0.14.0-dev-4632 control, which remains Maven-only
and ineligible.
The catalog-only packet verified after 33 provider requests and 12,392,944
bytes. Its digest is
`64179c3ec788724de9240385027d270315979e83d05f07da4d108574b888a4b3`.

The next publication provenance gap is a publisher record tying the adopted
Metro 1.5.0 compiler JAR to its release commit. The retained archive replay
matched the published bytes, and the publisher attestation lookups returned
404. Exact publisher compatibility guidance for Metro 1.5.0 with final Kotlin
2.5.0 also remains open.
[Metro archives](evidence/2026-12-27-metro-archives-adopted-pair.md) ·
[Publisher attestation](evidence/2026-12-27-metro-publisher-attestations.md) ·
[Exact Kotlin pair](evidence/2026-12-28-metro-exact-kotlin-pair.md).

The [authorized live Metro rehearsal](evidence/2026-12-28-live-metro-161-rotation.md)
qualified Metro 1.6.1 against 1.5.0 through the default six-catalog
rotation. The packet connects the official source interval and publisher
archives to the exact five-file diff, passing Android and iOS phases and
resume from the baseline receipt. The MNT-01 index is complete for this
candidate. Source-impact, selected-input and security gaps remain visible.

The [Kotlin dev compiler artifact check](evidence/2026-12-11-kotlin-dev-compiler-artifact.md)
matched and replayed all three companion byte proofs for one sampled
checkout. The focused Kotlin run completed published coverage and upstream
checks for the selected update. Standalone Kotlin build tags remain diagnostic.
The [adopted Toolchain 0.14.1 replay](evidence/2026-12-26-toolchain-0141-publication-binding.md)
binds its canonical publication, resolved tag and retained distribution bytes.
The [controlled Toolchain catalog rehearsal](evidence/2026-12-27-toolchain-catalog-interval.md)
binds stable and prerelease fixtures to source intervals from the adopted
baseline and resumes with the same provider ledger. It records why the
Maven-only lead cannot qualify. The
[live Toolchain replay](evidence/2026-12-27-toolchain-historical-interval.md)
binds the three exact historical publications and source intervals, including
the divergent endpoints. Its [delegated Gradle and AGP source trace](evidence/2026-12-27-toolchain-delegated-source-impact.md)
binds selected upstream blobs to Mobi's build, test and bundle entry points
in the original provider budget. The [historical upstream rotation](evidence/2026-12-27-toolchain-default-upstream-rotation.md)
replays both official stable intervals alongside controlled prerelease
acceptance and refusal in the six-family workflow. The
[fresh Toolchain catalog run](evidence/2026-12-27-toolchain-live-catalog.md)
completed both bounded listings and the tag advertisement in the default
collector. It recorded the remaining gaps in stable release notes, one
unrecognized tag and the Maven-only prerelease channel.
The [Toolchain stable notes replay](evidence/2026-12-27-toolchain-stable-notes.md)
binds the six historical stable release records to their official tag
commits. The release-note gaps remain open, and GitHub returned 404 for
two of the five source comparisons. The unrecognized tag is accounted for
as a non-versioned source ref. Refusal and resume were verified in the
same six-catalog run.
The [Toolchain Git ancestry replay](evidence/2026-12-27-toolchain-git-ancestry.md)
uses bounded official parent records to close both 404 comparison gaps.
The two pairs have unrelated histories, and the sealed endpoint tree deltas
match an independent native Git check. The six publisher-notes gaps remain
blocking.
The [Toolchain publisher notes replay](evidence/2026-12-27-toolchain-publisher-notes.md)
binds the official February 2024 announcement to 0.2.0. The bounded search
leaves 0.1.0 through 0.1.4 unmatched. The corrected article parser replayed
the captured bytes without spending additional requests or changing the
original ledger.
The [Amper launch-era search](evidence/2026-12-27-toolchain-launch-era-notes.md)
verified the 0.2.0 control and followed JetBrains' December update to the
original November announcement. The publisher articles provide launch and
update context, and exact notes for 0.1.0 through 0.1.4 remain unavailable in
the checked sources. The launch-era packet records the five evidence gaps.
The [Toolchain interval notes controls](evidence/2026-12-28-toolchain-interval-notes.md)
exercise the approved selection rule. Amper 0.1.3 → 0.2.0 was refused for
the intermediate missing 0.1.4 notes. The adjacent adopted 0.14.0 → 0.14.1
pair passed its notes and source interval checks. All five early notes gaps
remain visible and still block assessments that cross them.
The [historical development build replay](evidence/2026-12-27-toolchain-historical-development-build.md)
corroborates the build-info source claim and publisher checksum for one
Maven-only version within the original catalog ledger. Canonical release
eligibility and source-to-archive binding remain open.
The [Toolchain prerelease eligibility rehearsal](evidence/2026-12-28-toolchain-prerelease-eligibility.md)
refuses the exact Maven-only 0.14.0-dev-4632 selection, passes a controlled
publisher-backed 0.14.1-RC1, and verifies the adjacent historical stable pair
using the same catalog and ledger. The catalog preserves numbered development
builds and unresolved Maven-only entries.
The [historical archive budget check](evidence/2026-12-27-toolchain-historical-archive-budget.md)
confirms that the exact publisher archive exceeds the entire provider
byte budget and records the refusal before body acquisition.
The [historical Metro replay](evidence/2026-12-27-metro-historical-interval.md)
binds both releases, their source interval, compiler and runtime publications,
and release-pinned Kotlin compatibility tables. It verifies refusal and resume
in the same ledger. The release table covers Kotlin 2.5.0-Beta2. Exact publisher
guidance for the declared Metro 1.5.0 and final Kotlin 2.5.0 pair remains open
in this evidence.
The [Metro exact Kotlin pair replay](evidence/2026-12-28-metro-exact-kotlin-pair.md)
checks the dated publisher documentation and exact release-commit CI. The
final Kotlin 2.5.0 guidance in the checked tables begins at Metro 1.6.0.
The requested Metro 1.5.0 publisher claim remains open. Beta2-only evidence
is refused for final Kotlin, and the retained Mobi app checks retain their
original qualification scope.
The [Metro candidate planning control](evidence/2026-12-28-metro-candidate-planning.md)
uses the exact publisher Kotlin row and inclusive Metro range before patch
preparation. It refuses Metro 1.5.0 for final Kotlin 2.5.0 and refuses
Beta2-only evidence for final Kotlin. The 1.6.0 boundary passes the range
check and still requires paired qualification.
The [six-catalog Metro planning rehearsal](evidence/2026-12-28-metro-six-catalog-planning.md)
records the Metro 1.5.0 refusal before patch preparation, then verifies
both upstream members of a controlled compatible tuple. Interruption
after compatibility capture resumes with the same provider ledger.
Live candidate qualification remains part of MNT-01 acceptance.
The [Metro archive replay](evidence/2026-12-27-metro-archives-adopted-pair.md)
binds ten publisher archives to the two historical releases and matches the
adopted compiler and runtime bytes to the passing retained Android and iOS
simulator checks with Kotlin 2.5.0.
The [Metro attestation continuation](evidence/2026-12-27-metro-publisher-attestations.md)
checked both compiler JARs before the runtime archives and proved provider
resume and refusal under the original archive budget. GitHub returned 404
for every digest, so commit-to-binary attestation remains open.
The [default Metro rehearsal](evidence/2026-12-27-metro-default-attestation.md)
exercised the same archive and attestation stage through the six-catalog
rotation. A signed fixture verified offline, and a 404 remained open under
both policies. Required attestation blocked the candidate before patch
preparation, and provider resume preserved the same budget.
The [historical Clocks rotation](evidence/2026-12-27-clocks-default-historical-interval.md)
binds both official releases and their complete source interval to the exact
retained Xcode locks and package-manifest profiles. It proves refusal and resume
with the controlled catalogs and official Clocks requests in one bounded ledger.
The [historical Clocks paired qualification](evidence/2026-12-28-clocks-historical-native.md)
carries the same official interval through the exact two-file patch, Android
and iOS qualification, and resume after the baseline receipt in one packet.
Current advisory assessment and fresh candidate acceptance remain open.
The [historical Concurrency Extras rotation](evidence/2026-12-27-concurrency-extras-default-historical-interval.md)
reuses that verifier, matches both Xcode workspace states to their locks,
and proves the selected manifest can change while its Swift tools version
stays the same. It preserves the same refusal and resume boundaries.
The [historical TCA rotation](evidence/2026-12-27-tca-default-historical-interval.md)
extends the verifier to the coupled reporting change. It checks the three
source intervals, both Xcode workspaces, the Swift and Xcode declarations
and the selected product routing, with refusal and resume in the same ledger.
See the [published release scope evidence](evidence/2026-12-12-kotlin-published-release-scope.md).

## MNT-02

**Selected-input provenance.** Bind the relevant captured selected graphs,
compiler/plugin inputs and delivered bytes to independent ownership evidence.
Address SDK/local/directory and nested inputs, implicit/complete classpaths,
delegated conditions and embedded/shaded/native content within the declared
model. Inspecting an archive, finding coordinates or matching its outer bytes
alone cannot establish complete selected ownership or execution.

Acceptance: required provenance gaps close in both phases, with exact byte/graph
bindings and mismatch, unsupported-layout and missing-input controls. Unknown
requirements remain explicit. A fingerprinted directory is not a published file;
cache contents cannot be assumed selected or irrelevant.

The historical TCA 1.26.2 → 1.27.1 replay completed MNT-02 for its two
captured phases. Each phase verified 277 of 277 selected archives, all six
embedded containers, 87 AAR members across 86 owners and all 16 Swift pins.
Both Android and iOS tests and Debug builds passed. Normal resume reused
the saved native pair. The required Mobile CI gate passed on main at
`7602066` after the verifier changes merged.
[Receipt reuse PR #266](https://github.com/Mekate-Studio/Mobi/pull/266) ·
[Post-merge gate](https://github.com/Mekate-Studio/Mobi/actions/runs/53178997636/job/164690018072).

The [Metro bootstrap replay](evidence/2026-12-28-metro-toolchain-bootstrap-replay.md)
matched all 149 open Toolchain bootstrap archive identities per phase from the
reviewed 0.14.1 attribution and raised byte coverage to 243 of 277 per phase.
The replay resumed in the original provider ledger with zero added requests.
The [selected archive replay](evidence/2026-12-28-metro-selected-archives-advisories.md)
matched the last 34 selected archive identities per phase at the byte level.
The [fresh publisher replay](evidence/2026-12-28-metro-security-refresh.md)
refreshed the stale receipts. The [Metro classpath replay](evidence/2026-12-28-metro-classpath-closure.md)
closed explicit and implicit classpath ownership for that pair's captured
invocations. The [Metro embedded-content replay](evidence/2026-12-28-metro-embedded-ownership.md)
reproduced the six member comparisons per phase and reconciled the aggregate
conflict to the two selected AGP containers and their verified inner claims.

The simulator app assessment discovers SDK stubs from the actual linker record
and verifies the selected bytes against a bounded pre-link SDK inventory. New
stub paths within the supported SDK layout need no library-specific rule.
Uncaptured or changed selected bytes remain an explicit gap. The downloaded JAR
scanner keeps selected inputs first and bounds both file count and bytes.

Run the full assessment locally and resolve gaps by evidence type. A dependency
added to a captured graph or input record should enter the existing verifier
automatically when it has a supported identity, format and publisher. Report any
unsupported evidence or exhausted limit as incomplete in the same local result.
Bring a consolidated assessment or adoption proposal to review when the local
evidence supports it.

The [adopted Android transform rehearsal](evidence/2026-12-27-android-transform-coverage.md)
proves execution, local immutable workspace reuse and missing telemetry on
a controlled Gradle 9.8.1 fixture. It rechecks the retained MapLibre Debug
capture against the adopted Android sources. The fresh Debug run remains
incomplete in that packet at the bounded local repository request limit. The
[verified Maven-cache rehearsal](evidence/2026-12-27-android-maven-cache-reuse.md)
completed fresh Android Debug and the selected MapLibre ARM64 transform using
30 loopback probes with zero response bytes charged.

The delegated assessment observes named and detached resolutions during the
generated Android builds. It records declared validation reads separately from
observed resolutions and retains uncovered or failed scopes. Selected
Maven AARs and KLibs enter the existing publication queue through exact resolver
and download identities, including opaque Gradle inputs with a unique publisher
address. Generated Android AARs bind to the successful producer task and the
bytes selected by the delegated resolver. Kotlin/Native bundled library
observations use the guarded library loader and bind to the compiler process,
arguments and invocation window.

The verifier can reuse reviewed Toolchain distribution member evidence from
the local assessment store. It checks the source-bound review receipt and the
distribution pin before binding each selected member by exact bytes. Advisory
collection uses fresh results. Embedded JAR claims use bounded publisher class
comparisons and reuse fresh bodies from sealed packets. Canonical class models
can verify rewritten constant pools and a unique package-prefix relocation when
the class models and relocated resource references agree. The supported ANTLR
layout also has its dedicated comparison.
Unresolved entries remain visible in the paired security report.

The index routes known provenance requirements here. New unclassified security
gaps remain visible as `unmapped_gaps` and block this milestone until deliberately
classified and addressed. It grants no broader coverage than the original packet.

The [Kotlin 2.5.0-RC to 2.5.0 replay](evidence/2026-12-26-kotlin-selected-classpaths.md)
independently rederived selected classpath closure for both phases of the
captured local qualification. It verified every explicit input, the implicit
compiler inputs and selected plugins, and refused missing or changed evidence.
This closes the selected classpath gap for that retained pair. Other capture
scopes and wider MNT-02 provenance requirements remain tracked separately.

The selected Emoji2 repackaged JAR matched its exact published AAR member
against both retained Kotlin captures using one fresh request. The wider
selected-input coverage remains open. See the [AAR member evidence](evidence/2026-12-12-selected-repackaged-aar-member.md).

One bounded publication request matched the selected MapLibre 13.3.0 AAR
and its exact `classes.jar` in both warm Kotlin captures. The archive and
member now have publisher-byte evidence for those captures. Compiler
invocation-time and wider ownership requirements remain open. See the
[MapLibre AAR evidence](evidence/2026-12-16-maplibre-aar.md).

The selected ICU4J 79.1 JAR has publisher-byte evidence in both retained
Kotlin phases. Its ordinary checksum request returned 404, and a single
capture-sized artifact request matched the selected file and archive in
each phase. See the [ICU4J JAR evidence](evidence/2026-12-17-icu4j-jar.md).

Both retained Kotlin phases have publisher-byte evidence for their selected
Swift exporter JARs. The 2.5.0-RC and 2.5.0 publications each matched their own
capture after the checksum sidecars returned 404. See the
[Swift exporter JAR evidence](evidence/2026-12-17-swift-exporter-jars.md).

The selected Kotlin compiler JARs and their matching archive observations
have publisher-byte evidence in both retained phases. A scoped verification
streamed each publication through SHA-256 using bounded ranges. Full-run evidence
reuse, invocation-time provenance and broader coverage remain open. See the
[Kotlin compiler JAR evidence](evidence/2026-12-17-kotlin-compiler-jar-ranges.md).

The retained Kotlin replay identified seven local KLib producers in each phase.
New captures can bind the bytes supplied to Kotlin/Native for those local
simulator inputs, including the test runner link. The
[compile-time KLib evidence](evidence/2026-12-18-ios-klib-compiler-bytes.md)
builds on the [original producer evidence](evidence/2026-12-12-local-klib-producers.md).

The simulator Debug assessment also binds the explicit KLib and bridge inputs
to the Swift export archive that Apple’s linker selects for the app. A warm
build must validate the archive receipt before reuse. See the
[Swift export archive evidence](evidence/2026-12-18-swift-export-app-archive.md).
The [implicit stdlib receipt](evidence/2026-12-18-kotlin-native-stdlib-bytes.md)
also binds the bundled stdlib selected by that archive compiler and checks the
cached archive's stdlib identity before reuse.
The [platform KLib evidence](evidence/2026-12-18-swift-export-platform-klibs.md)
binds the resolved iOS simulator platform libraries and their observed compiler
cache state to the same archive receipt.
The [SkParagraph member evidence](evidence/2026-12-18-swift-export-skparagraph-members.md)
binds one native archive from the selected Skiko KLib to its exact objects in
the app-linked `libMobiNative.a`.

The adopted Android Debug capture matched the selected resource JAR to its
executed delegated task. The [paired Kotlin replay](evidence/2026-12-18-android-resource-jar-compiler-bytes.md)
then matched the bytes parsed during app compilation in both phases. See the
[original Android R.jar producer evidence](evidence/2026-12-12-selected-android-r-jar.md).

The retained Kotlin captures bind all six selected Android compiler output
directories per phase to their executed compile tasks. The paired
[Android directory byte replay](evidence/2026-12-18-android-output-directory-bytes.md)
matched those directories at all 26 classpath and friend consumer pairs in
each phase. See the [original producer evidence](evidence/2026-12-13-android-output-directory-producers.md).

The selected Android 37.0 SDK JAR and platform properties matched Google's
published revision 2 archive in both retained Kotlin phases. New assessment
packets collect the same proof with phase attribution under their existing
provider budget. The compiler report records the publisher match separately
from Maven coverage. See the
[SDK compiler input evidence](evidence/2026-12-13-sdk-compiler-input-binding.md).
The owned Android jobs also sample the selected SDK JAR at their endpoints
and check that every selected compiler span fits inside one command window.
The endpoint report counts the enclosed spans. See the
[Android SDK command-window evidence](evidence/2026-12-13-sdk-command-windows.md).
A bounded JFR probe observed SDK file reads, with no complete Kotlin caller
stacks or payload digests. See the
[SDK file-read feasibility evidence](evidence/2026-12-13-sdk-file-read-feasibility.md).
The [paired SDK compiler-read evidence](evidence/2026-12-18-android-sdk-compiler-bytes.md)
matched the published archive bytes in all 11 selected Kotlin invocations in
each phase, including cached index lookups bound to their originating read.

## MNT-03

**Security and provider coverage.** Complete fresh advisory collection for both
captured query sets, independent byte/provenance checks and a meaningful finding
comparison. Resolve required missing-reference, network, pagination, request/byte
budget and archive-limit gaps through bounded automation. Preserve baseline
versus candidate and infrastructure attribution, provider freshness and cleanup.

Acceptance: the whole security stage, both advisory phases and finding comparison
are complete, with provider failure/recovery, tamper and freshness controls. This
milestone remains blocked by MNT-02 while selected-input evidence is incomplete.

The same TCA replay completed MNT-03 for the captured pair. Each phase
ran 1,042 advisory queries. The full delta retained 99 findings and recorded
zero introduced or resolved. Offline verification reproduced all 111 OSV
responses with zero additional requests. The run reused 198 publication
receipts, including 28 AAR receipts across Maven Central endpoints, and sealed
within 211 of 384 requests and 214.7 of 256 MiB. Its packet digest is
`1a82275efaecd175e603932beac75955107600d3c0ffd582af192decdfeb5e90`.
[Receipt reuse PR #266](https://github.com/Mekate-Studio/Mobi/pull/266).

Fresh, paired archive fallback matches from a normal assessment can be reused
automatically after the packet, transport receipt and retained body pass replay.
The publication queue also reuses fresh whole responses from sealed packets
when their bytes and any selected AAR members match the current captures.
The [paired Metro replay](evidence/2026-12-28-metro-paired-security-replay.md)
measured the reduction from 400 phase-specific publication groups to 202 in
one queue and verified 149 matching retained publications offline.
The [Metro advisory follow-up](evidence/2026-12-28-metro-selected-archives-advisories.md)
verified all 123 additional shared queries at the retained source capture.
Those responses were stale at the Metro capture and require refresh before
they can enter the finding comparison.
The [fresh Metro follow-up](evidence/2026-12-28-metro-security-refresh.md)
refreshed the 27 publisher receipts and 123 queries in a fresh ledger. Both
captured query sets completed with 99 shared advisory IDs. The
[owner-based Metro replay](evidence/2026-12-28-metro-owner-advisories.md)
regenerated both sets from the verified classpath and embedded claims, reused
all fresh OSV responses, and reproduced the finding delta after resume.
The [historical assess-releases run](evidence/2026-12-28-metro-assess-releases.md)
recorded both ownership proofs and the advisory delta in one assessment
packet. It resumed after the native checkpoint and after a charged OSV
failure, preserving the ledger deadline and charges.
Additional bounded archive passes derive candidates from both captured selected
graphs and reuse recorded missing checksum responses. For the supported ANTLR
relocation, qualification retains the exact container and comparison libraries
and assessment acquires the publisher JAR through the shared request budget.
Passing advisory queries alone does not close it. Complete evidence can still
produce findings requiring explicit human risk decisions; zero findings is not a
workflow implementation requirement.

The [paired Kotlin advisory replay](evidence/2026-12-26-kotlin-advisory-replay.md)
reconstructs both query sets from the captured selections, checks their exact
provider responses, and reproduces the historical finding delta. Controlled
resume exercises the same 384-request ceiling and refuses the next request.
Fresh provider coverage remains an acceptance condition for future packets.

The [Swift provider check](evidence/2026-12-27-swift-provider-check.md)
matched official GitHub source identities and fresh OSV results for all 16
pins in the adopted Swift lock. The controlled Clocks pair recovered from a
charged provider failure, passed both native phases, and verified its packet
at 43 of 384 requests. The live check covers the adopted lock. Full live
security coverage for a future candidate remains an acceptance condition.

The normal paired assessment now matches Swift provider evidence to the
phase-owned checkouts observed by Xcode. Its query builder replayed all 16
adopted Swift commits against the retained OSV batch. The controlled pair
proved a provider pause after native qualification, refusal of an edited
checkout witness, and reuse of both phases on resume in one ledger.

The [combined Kotlin and Swift replay](evidence/2026-12-27-kotlin-swift-combined-rehearsal.md)
verified 277 selected archives and all 16 Swift pins per phase. It
reproduced the advisory delta and reused the completed native pair after
interruption. The verified packet charged 278 of 384 requests and
171,681,232 bytes within the 256 MiB budget.

A local Kotlin 2.5.0-RC to 2.5.0 run completed native qualification and both
advisory phases, with 264 verified compiler publication inputs and 915 advisory
queries per phase. It matched 95 simulator SDK stub paths per app link.
Follow-up replays against the same sealed inputs matched all 59 paired selected
Maven JARs and 198 embedded ANTLR classes in each phase. The run and its replays
used 311 of the existing 384 provider requests, including compiler range
preparation. Complete selected classpaths, delegated configuration coverage,
non-JAR ownership and broader embedded attribution still block security.

An aggregate byte refusal now leaves that publication pending while smaller
ones continue within the existing queue bounds. The offline replay recovered
43 additional checksum matches per phase. Fresh provider and selected-input
coverage remain open. See the
[queue replay evidence](evidence/2026-12-13-publication-queue-byte-deferrals.md).

Capture-sized direct downloads brought the same offline replay to 173 verified
baseline inputs and 172 candidate inputs. Smaller AAR attempts under aggregate
byte pressure raised coverage to 222 verified inputs in each phase. Broad
selected-input and fresh paired provider coverage remain open. See the
[direct download replay](evidence/2026-12-13-direct-publication-size-bounds.md)
and [AAR size replay](evidence/2026-12-13-aar-publication-size-bounds.md).

For a later retained checkpoint, compact checksum reservations raised the
paired replay from 223 to 227 verified inputs per phase. It left 38 pending
publications at the existing request ceiling. See the
[compact checksum replay](evidence/2026-12-13-compact-publication-checksums.md).

The local queue can also reuse fresh whole-file checksum receipts from one
prior sealed assessment. The retained replay verified 77 inputs in each
phase within the receipts' original validity window and refused them at the
later checkpoint. See the [fresh checksum reuse evidence](evidence/2026-12-14-fresh-publication-checksums.md).

The warm Kotlin 2.5.0 assessment reused 53 sidecars and processed all 210
publications at the same provider request ceiling. It verified 259 inputs
per phase. A follow-up replay reused exact JAR receipts for nine archive
claims per phase, including five missing matches. Archive provenance and
security coverage remain incomplete. See the [JAR publication reuse
evidence](evidence/2026-12-15-compiler-jar-publication-reuse.md).

The comparison of the recorded OSV queries now shows overlap and changed
advisory bindings. In the retained Kotlin replay, both phases returned the
same 64 advisory IDs for the same matching queries despite 16 phase-only
queries on each side. The full security comparison remains incomplete. See
the [advisory query comparison evidence](evidence/2026-12-16-advisory-query-comparison.md).

A paired replay verified published bytes for 156 of 160 selected archive
observations without a resolver ownership record in each phase. Four stayed
unresolved. Whole-file fallback now skips captures above the per-response
limit after a failed checksum lookup when no phase can match a smaller body.
The affected replay would save five requests and 40 MiB of reservations.
See the [publication fallback evidence](evidence/2026-12-16-whole-publication-fallback.md).

The cold Kotlin run on merged main confirmed the five avoided downloads
and verified 233 inputs per phase. It reached the request ceiling with 27
publications still pending. The development compiler sample used about
102 MiB before the publication queue started. It now runs after selected
candidate evidence and records a refusal when the remaining budget is
insufficient. See the [compiler sample replay](evidence/2026-12-16-selected-evidence-priority.md).

## MNT-04

**Approval-to-adoption handoff.** The
[controlled apply command](release-assessment.md#apply-a-controlled-packet)
requires a separate decision bound to the packet, source, policy, scope, patch
and rendered diff. It uses the owned checkout and recovery journal shared with
the Clocks rehearsal. Live application, final validation and PR creation
remain maintainer steps.

The [live eligibility check](release-assessment.md#check-live-apply-eligibility)
uses maintainer preview to bind a complete official candidate, paired
qualification and the reviewed diff. The controlled proof simulates the live
source classification while exercising the ordinary packet verification and
preview decision. The normal command refuses the controlled packet. Retained
Clocks and deferred Metro both stop before patch handling.

The [official apply command](release-assessment.md#apply-an-approved-official-patch)
requires both the exact preview decision and a separate apply decision. It
binds both to the reverified patch and uses the paired native receipts to
verify the copied baseline and candidate. The rehearsal uses a decision
restricted to disposable writes and restores the baseline after verifying the
exact resulting diff. The official TCA 1.26.2 to 1.27.1 packet exercised this
handoff. Its separately approved live apply retained the exact three-file
diff, which shipped in [PR #255](https://github.com/Mekate-Studio/Mobi/pull/255).
After the hosted Ruby bootstrap fix in [PR #256](https://github.com/Mekate-Studio/Mobi/pull/256),
both native debug builds passed on the same
[post-merge commit](https://github.com/Mekate-Studio/Mobi/actions/runs/52825184250).
New completion indexes record this scoped handoff as workflow evidence. The
recorded index version governs historical verification. Future candidate
approvals still bind to their own packets and diffs.

The generic Clocks apply path uses the retained 1.0.6 to 1.1.1 packet for
separate exact approval of both changes. It runs the native pair under the
original assessment identity and verifies both source snapshots before
retaining the diff and the local draft PR summary. The shared rollback
journal records each write and verifies both baseline files before cleanup.

The [controlled dry run](evidence/2026-12-26-approval-preview.md) exercises the
exact-packet preview and its refusal paths. The verified diff and draft PR
summary are available before any live adoption work. A separate [controlled
apply and rollback](evidence/2026-12-26-adoption-rollback.md) applied the same
diff in a disposable checkout, passed the paired JVM checks, and restored
the original bytes after a forced failure. The [abrupt termination rehearsal](evidence/2026-12-26-adoption-crash-recovery.md)
recovered from the journal after the write and before the candidate JVM check.
The [interrupted JVM rehearsal](evidence/2026-12-26-adoption-mid-jvm-recovery.md)
stopped the owned process group before restoring the original bytes, preserved
an unrelated process, and refused recovery when the ownership receipt conflicted.
The [successful apply rehearsal](evidence/2026-12-26-adoption-apply.md) completed
paired qualification and retained the final Git diff matching the approved
fixture diff.

The shared [preview command](release-assessment.md#preview-an-exact-packet)
reports a sealed deferral before patch handling. The Metro 1.5.0 to 1.6.1
packet stayed deferred with `security_decision_required` and the controlled
apply command stopped before workspace allocation. The same preview reported
`approval_required` for the controlled Maven fixture and refused approval
from an earlier packet for the same diff. After exact rehearsal approval,
the fixture passed both JVM checks, retained the reviewed diff byte-for-byte
and removed its write workspace.

The retained [Clocks two-file patch](evidence/2026-12-28-clocks-historical-native.md)
exercises exact-packet approval for a Swift manifest and Xcode lockfile.
Simulated provider expiry and a changed lockfile both blocked before writing.
The applied source snapshots matched the sealed Android and iOS phase receipts.
An interruption after the manifest write exercised recovery of the partial
transaction. Recovery refused an unexpected lockfile edit and, after it was
removed, verified both baseline files byte-for-byte before cleanup.
The same approved patch also passed a fresh Android and iOS test and Debug
build in both phases on the iOS 27.3 simulator runtime. Xcode resolved all
16 pins in each lock from verified local mirrors, and the historical
assessment ledger was unchanged.

Acceptance: implement a concrete review packet and recorded human decision bound
to source, candidate patch, policy, scope and evidence identities/freshness;
revalidate them before applying only the approved patch. Refuse missing approval,
changed source/patch/policy, stale evidence, mismatched scope and interrupted or
failed execution. Preserve rollback, owned-resource recovery and cleanup. Validate
final contents, then open one actual adoption PR; hosted CI and human merge are
separate. No private infrastructure or mandatory AI service is required.

Prove the handoff's positive/refusal paths with executable contracts and isolated
end-to-end evidence. A live adoption waits for a complete recommendation and the
maintainer's exact-packet approval. Fixtures cannot invent that live approval.
Age/risk exceptions, merges, signing/delivery and workaround retirement remain
explicit human decisions. Adopt/defer/reject/incomplete are assessment outcomes.

## Supporting evidence and finish line

Keep impact, constraints, qualification, cleanup and evidence-export results
visible separately. Their recorded stage state and capability limits survive;
passing native development checks establish no device/exact-OS-floor,
restoration, Shared Home UI runner or signed-delivery acceptance. Missing stages,
no started candidate, operation failure and report gaps remain explicit.

The finish line is complete local assessment, a reviewable recommendation, exact
human approval when adoption is proposed, and one validated adoption PR. Evidence
verification alone grants no permission. Manual new-release assessment stays
gated while the existing automated prerequisite is incomplete. A supported
candidate can be deferred or rejected without adopting anything.

After these milestones, interop retirement, generated/compiler warning debt,
Shared Home UI coverage, copy/public-interface and visual documentation, device
acceptance and old PR disposition remain separate backlog work. Finishing the
workflow does not automatically close those tasks. Each needs actual-code
evidence and its own relevant decisions.
