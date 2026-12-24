# Maintenance workflow completion

This is the finite completion contract for the currently declared release-assessment
scope. The [backlog](backlog.md) retains the implementation history and later app
work. Four milestones remain; they are completion areas, not a PR count or effort
percentage. Input-match counts measure one subset only.

The scope is the existing six families: Toolchain, Kotlin/exporter, Metro, TCA,
Clocks and Concurrency Extras, with stable and all published prerelease versions.
Unpublished nightlies and additional families remain explicitly outside that
provider scope. One bounded candidate is qualified per run; other version
outcomes remain visible. Expanding scope requires an explicit implementation and
qualification change, not a silent completeness claim.

A focused `assess-releases --component NAME` run collects only the named
family's catalog and assessment. It uses the same provider limits and cannot
close the all-family prerequisite. The scheduled rotation still covers every
declared family.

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

Acceptance: source-bound catalog and interval/authority results satisfy the
existing required stage, with positive and refusal controls for missing, moved,
ambiguous, stale and overflowing evidence. Demonstrate a fresh end-to-end
candidate result; no manual release investigation substitutes for automation.

Next cohesive increment: resolve catalog/publication identity blockers in the
retained official evidence model, then run the full automation. Do not fetch or
interpret candidate evidence manually while the prerequisite is open.

The [Kotlin dev compiler artifact check](evidence/2026-12-11-kotlin-dev-compiler-artifact.md)
matched and replayed all three companion byte proofs for one sampled
checkout. The focused Kotlin run completed published coverage and upstream
checks for the selected update. Standalone Kotlin build tags remain diagnostic.
Toolchain still needs canonical publications and archive/source binding.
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
Fresh, paired archive fallback matches from a normal assessment can be reused
automatically after the packet, transport receipt and retained body pass replay.
The publication queue also reuses fresh whole responses from sealed packets
when their bytes and any selected AAR members match the current captures.
Additional bounded archive passes derive candidates from both captured selected
graphs and reuse recorded missing checksum responses. For the supported ANTLR
relocation, qualification retains the exact container and comparison libraries
and assessment acquires the publisher JAR through the shared request budget.
Passing advisory queries alone does not close it. Complete evidence can still
produce findings requiring explicit human risk decisions; zero findings is not a
workflow implementation requirement.

Next cohesive increment: combine selected ownership coverage and provider
completion into a source-bound paired result, showing actual request/time/storage
cost. Do not silently raise limits or discard unresolved inputs to claim success.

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

**Approval-to-adoption handoff.** The generic assessment-to-approved-patch handoff
is not implemented. Existing scoped Toolchain risk/adoption machinery does not
establish this general capability and must not be reused across source/packet
boundaries. Assessment commands currently authorize no adoption or PR creation.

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
