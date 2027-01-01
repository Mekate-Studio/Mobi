# Maintenance backlog

## First rule: automate assessment before assessing new releases

No further manual assessment of new releases until the assessment automation is
operational. Discovery/notification alone does not satisfy this requirement.
Normal cleanup validation against the adopted tuple is allowed. Do not manually
investigate open dependency-update candidates while this prerequisite is unmet.

## Assessment-to-adoption workflow

Complete each dependency assessment locally, end to end, before requesting
approval for an exact adoption packet. After approval and identity/freshness
revalidation, apply the reviewed patch and open one adoption PR. Keep merge
separate. Do not publish intermediate investigation PRs. The automation's own
implementation PR is separate from dependency adoption. Preserve raw evidence
locally/with CI artifacts and publish only compact decision evidence.

## Completion contract and current ordering

Use the [finite completion matrix](maintenance-completion.md) to track the
remaining workflow work. New automated packets expose the same MNT-01–04 IDs,
source-bound blockers and supporting stage states. This supplements the dated
history below; completed implementation slices do not establish complete workflow
coverage or a meaningful completion percentage.

1. [MNT-01](maintenance-completion.md#mnt-01) remains open for official release,
   publication and source binding across eligible upgrade intervals.
   The [Kotlin dev compiler artifact check](evidence/2026-12-11-kotlin-dev-compiler-artifact.md)
   matches and replays all three JARs for one sampled checkout. The
   [focused Kotlin run](evidence/2026-12-12-kotlin-published-release-scope.md)
   completed publication and source checks for the selected update.
   The [adopted Toolchain 0.14.1 replay](evidence/2026-12-26-toolchain-0141-publication-binding.md)
   verifies publication and archive binding for that retained case. The
   [controlled Toolchain rehearsal](evidence/2026-12-27-toolchain-catalog-interval.md)
   verifies stable and prerelease interval binding, Maven-only refusal and
   resume. The [live historical replay](evidence/2026-12-27-toolchain-historical-interval.md)
   binds the three exact pinned publications and their source intervals.
   The [six-catalog replay](evidence/2026-12-28-official-six-catalog-rotation.md)
   verified the pins adopted at the time. Toolchain's five early notes gaps
   stay visible and block only intervals that cross them. Maven-only builds such as
   `0.14.0-dev-4632` remain visible and ineligible. Metro's exact publisher
   compatibility claim for 1.5.0 with final Kotlin 2.5.0 and its
   commit-to-binary attestation remain open.
2. [MNT-02](maintenance-completion.md#mnt-02) remains open for broader selected
   graph and byte provenance, including implicit classpath inputs and embedded,
   native, SDK and local inputs where existing ownership proofs do not cover
   the captured graph. The selected-archive, classpath and embedded-content
   proofs in the Metro replay cover that exact build pair. The TCA 1.26.2
   → 1.27.1 replay completes MNT-02 for its captured phases, with
   277 selected archives, six embedded containers and 87 AAR members across
   86 owners per phase. [Receipt reuse PR #266](https://github.com/Mekate-Studio/Mobi/pull/266).
3. [MNT-03](maintenance-completion.md#mnt-03) remains open for broader paired
   advisory coverage. The Metro replay reproduced the finding delta from
   verified owners for both phases. The TCA replay completes MNT-03 for its
   selected inputs in the same sealed packet as its ownership evidence.
   It retains 99 findings, with zero introduced or resolved. Each future packet
   needs fresh provider evidence and a complete delta for its selected inputs
   within its run budget. Keep inherited findings visible and block new or
   increased exposure pending the maintainer's decision.
4. [MNT-04](maintenance-completion.md#mnt-04) now records the scoped live
   exact-packet approval and apply for TCA 1.26.2 → 1.27.1. The reporting fix
   preserves verification of historical packets using their recorded index
   versions. Future approvals still bind to their own packets and diffs.
   [TCA adoption PR #255](https://github.com/Mekate-Studio/Mobi/pull/255),
   [reporting fix PR #258](https://github.com/Mekate-Studio/Mobi/pull/258).
5. Continue remaining app-maintenance items 3–8 below using that operational
   workflow where release assessment is needed. Keep device/delivery acceptance
   and human decisions separate.

Keep small reviewable implementation PRs, but complete each candidate assessment
locally before requesting approval; do not publish investigation PRs. Merge
remains the maintainer's decision. No manual release assessment is authorized
while the existing automation prerequisite remains incomplete.

## Renovate cutover and queue delivery

Hosted Renovate is disabled for Mobi. The repository cleanup removed its
configuration and tool pins. After the required gate passed on `main` following
PR #262, the legacy Renovate PRs were closed as superseded.
[Cleanup PR #260](https://github.com/Mekate-Studio/Mobi/pull/260),
[post-merge gate](https://github.com/Mekate-Studio/Mobi/actions/runs/53033567978/job/164225420126),
[PR #31](https://github.com/Mekate-Studio/Mobi/pull/31),
[PR #32](https://github.com/Mekate-Studio/Mobi/pull/32),
[PR #33](https://github.com/Mekate-Studio/Mobi/pull/33).

The verified offline queue on `main` covers 175 active declarations in 19
groups and includes all five monthly review routes. Use it as the temporary
fallback while hosted delivery is pending. For the January 4, 2027 scheduled
watch, verify that the hosted queue matches the sealed report for the exact run
commit and that the queue and published summary include all five routes.
[Monthly routes PR #259](https://github.com/Mekate-Studio/Mobi/pull/259),
[Dependency Compatibility workflow](https://github.com/Mekate-Studio/Mobi/actions/workflows/dependency-compatibility.yml).

## CI routing for assessment tooling

Extend the existing Ubuntu assessment-contract route for maintenance-only
changes to evidence collection, replay, and reporting. Evaluate a separate
maintenance workflow if it simplifies the required PR gate. In either design,
assessment-only PRs should satisfy that gate without Android or iOS app builds.
Mixed changes and changes to app, build, or delivery behavior keep their
app-specific Mobile CI checks. The full paired adoption assessment and any
native evidence checks still run locally before approval.

Use assessment-only and mixed-change fixtures to prove the routing and gate
behavior. Measure the hosted jobs and queue delay saved. Keep the workflow thin
and reuse the repository's contract scripts. [PR #209](https://github.com/Mekate-Studio/Mobi/pull/209)
passed its local archive verification while macOS runner capacity blocked the
hosted Android and shared tests.

On December 25, 2026, the active `main` ruleset listed `Pull request gate`
as its sole required status check. The existing Ubuntu route passed that gate
on the assessment-only PR #234 in **1 minute 26 seconds** from run creation,
with **52 seconds** in the assessment job and five jobs skipped. The
full-validation PR #227 reached the gate in **25 minutes 44 seconds**. Its
assessment job took **50 seconds** and Android debug build started
**23 minutes 5 seconds** after classification finished. These are historical
observations for different changes. Use matched assessment-only and mixed
fixtures and measure the actual hosted result when extending the allowlist.
Full paired native adoption qualification stays local.
[Active rules for main](https://api.github.com/repos/Mekate-Studio/Mobi/rules/branches/main),
[PR #234 workflow run](https://github.com/Mekate-Studio/Mobi/actions/runs/50900231627),
[PR #227 workflow run](https://github.com/Mekate-Studio/Mobi/actions/runs/50794048090).

The existing pull-request classifier routes the adopted Metro provenance checker,
Metro archive evidence, watch history and its test through the Ubuntu contracts
when those paths change on their own or with documentation. Classifier and gate
fixtures cover that selection and mixed changes. Shared assessment entry points,
packet verification, application, build and routing-policy changes still select
full validation when mixed with these files.

PR #268 reached the required gate in **18 minutes 22 seconds** from run creation,
with **1 minute 28 seconds** in Ubuntu contracts. Its shared assessment entry
point and packet verification changes selected full validation. PR #234's
**1 minute 26 seconds** remains the hosted assessment-only reference. These
are observed timings for different PRs. The expanded route still needs a hosted
measurement on a subsequent assessment-only change.
[PR #268 required gate](https://github.com/Mekate-Studio/Mobi/actions/runs/53198421090/job/164746644852).

## Ordered increments

1. **Complete in [PR #136](https://github.com/Mekate-Studio/Mobi/pull/136):**
   remove the unused Gradle preseed helper pair and its obsolete Renovate and
   inventory tracking. Preserve Toolchain delegated Android Gradle/AGP bootstrap
   and the retired state of the hand-maintained iOS bridge. Correct the live
   index while retaining dated historical evidence and qualification limits.
2. **In progress:** implement bounded automated assessment, reusing existing repo-owned
   maintenance/release-watch workflows, scripts, policy and relevant configured
   app automations. Audit them first; avoid duplicate schedules or reminders.
   Keep CI thin, operational behavior in scripts, and no mandatory private
   infrastructure or AI service in the public architecture.

   Assess stable **and all prerelease** versions. Cover official releases,
   source and documentation across the relevant interval; applicability to
   actual Mobi code and the selected graph; dependency/security provenance and
   freshness; affected workaround IDs; supported replacement leads; and
   meaningful change-relevant qualification checks. Emit explicit incomplete
   and blocked states rather than treating missing evidence as success.

   For Swift export, use official Kotlin docs/implementation as primary
   authority, the official Kotlin/swift-export-sample as supporting guidance,
   and relevant YouTrack issues including KT-64572 and KT-80305. A parent issue
   closure or release alone cannot establish retirement.

   Bound execution, concurrency, caching, resource cleanup and provider
   requests. Preserve baseline-versus-candidate failure attribution. Commit
   compact results and proposed next slices against the current app; keep raw
   inventories/logs ignored or as CI artifacts. Show an end-to-end automated
   assessment result before declaring this prerequisite complete. Surface
   meaningful decisions with code and execution cost visible; prepare concrete
   evidence before requesting critical approvals.

   The [November 26 automated result](evidence/2026-11-26-automated-release-assessment.md)
   passes both native phases and cleanup. Source-format, selected-input
   provenance and provider/catalog gaps keep this prerequisite open. Continue
   those automation slices; do not resume manual release assessment.

   [PR #137](https://github.com/Mekate-Studio/Mobi/pull/137) merged the first
   working assessment pipeline. Paired provider collection prioritizes both phases'
   advisory queries and shared records before checksum leads, under the same
   request cap. The [paired-stage check](evidence/2026-11-26-paired-advisory-collection.md)
   completes advisory requests for both captured query sets. Source-format,
   selected-owner provenance and catalog work remain.

   The [source-analysis slice](evidence/2026-11-28-jvm-source-formats.md) adds bounded service-configuration and JVM
   API-dump interpretation, preserving complete endpoint context, overloads and
   qualified reference leads. It retains dynamic service ownership and all
   unsupported formats as blockers; it does not establish retirement.

   The [selected-artifact slice](evidence/2026-11-28-selected-artifact-provenance.md)
   joins observed resolver scopes to exact archive/plugin byte identities. Its
   paired replay binds 79 archives per phase; at that stage, 689 scanned archives
   and two compiler-plugin owners per phase remained unassigned. Continue archive-owner,
   complete target-classpath and shaded-content gaps alongside source/catalog
   coverage. No complete provenance or service-consumption claim is established.

   The [compiler-plugin slice](evidence/2026-11-29-compiler-plugin-ownership.md)
   now binds both selected plugin inputs per retained phase to independent
   published bytes, using scoped executed settings and official version-bound
   Toolchain source. Transitive plugin graphs, complete classpaths, unassigned
   archives, shaded/native internals, service ownership and source/catalog gaps
   still require automation. This stage renews no advisory or approval packet.

   The [explicit compiler input slice](evidence/2026-11-29-compiler-classpaths.md)
   adds scoped ordered library/classpath capture before cleanup. Its retained
   replay recovers 264 file fingerprints per phase and observes input-byte
   matches for 32 previously unassigned archives. It keeps 14 missing retained
   output paths and 11 unbound SDK argument occurrences visible. Complete and
   implicit classpaths, owner/shaded provenance, service and source/catalog
   coverage remain open; no absent match establishes irrelevance.
   The [library publication slice](evidence/2026-11-29-compiler-library-provenance.md)
   independently verifies 45 input files per retained phase, including 24 AAR
   members, and 29 previously unassigned archive matches. Its paired library
   advisory subset completes within existing bounds. Missing checksums,
   deferred publications, unsupported native/nested inputs, complete runtime
   graphs, shading and source/catalog gaps remain. Continue automation; this
   does not renew the old packet or authorize manual new-release assessment.
   The [publication queue slice](evidence/2026-11-29-publication-queue.md)
   removes repeated first-batch deferral: its bound paired recovery finishes
   197 publication URLs over seven batches, verifying 255 inputs per phase and
   all 37 archive intersections. Five inputs remain unverified after transport
   failures, alongside eighteen unsupported/missing leads and wider graph,
   source/catalog gaps. Full-assessment recovery/approval is not inferred from
   this scoped publication result; manual new-release assessment stays gated.
   The [fresh assessment/checksum correction](evidence/2026-11-29-archive-checksum-transport.md)
   records passing native phases and complete advisory collection on current
   main. Broader impact, catalog and provenance gaps still block recommendation.
   The optional checksum replay charges 200,960 bytes within the actual remaining
   allowance; missing sidecars and seven request-cap refusals stay incomplete.
   Rerun the full automation after merge; neither this replay nor the earlier
   packet authorizes adoption or manual release assessment.
   The [paired missing-checksum slice](evidence/2026-11-30-paired-checksum-failures.md)
   shares original matching 404 receipts within one collection, saving repeated
   requests without hiding missing evidence. Its retained-input replay attempts
   both phases using 32 requests and 114,944 bytes, within the original remaining
   limits. Retry from merged main through the full automation; source/catalog,
   missing bytes, claim caps and broader provenance still require coverage.
   The [protobuf slice](evidence/2026-12-01-protobuf-source-impact.md) interprets
   complete retained schema endpoints and preserves field/oneof/enum records.
   Generated ownership is still unproven; absence of a credited authored match
   establishes no irrelevance. Continue source/selected-graph coverage and run
   fresh full automation after merge. The old packet's provider evidence is stale;
   this replay renews no assessment or approval and changes no Renovate ceiling.
   The [selected service slice](evidence/2026-12-02-selected-compiler-services.md)
   connects changed provider contributions to selected compiler artifact bytes
   and invocation scopes. Descriptor/member presence is not execution or complete
   classloader proof; service/protobuf consumption, wider source/graph provenance
   and catalog gaps remain. Keep new-release assessment gated and run fresh full
   automation after merge; no risk grant or Renovate ceiling is changed.
   The [provider execution slice](evidence/2026-12-03-compiler-provider-execution.md)
   records 14 factory method attempts per phase in a fresh full assessment.
   Startup identity and an observed parent's recorded Java launch bind short
   compiler JVMs without expanding live signaling rules. Both native phases
   and cleanup passed; defining bytes, initialization, complete classloader
   coverage and wider source/provenance/catalog gaps remain. Continue those
   automation gaps and keep manual new-release assessment gated. No adoption,
   risk exception, workaround retirement or ceiling change was authorized.
   The [tag inventory slice](evidence/2026-12-03-release-tag-inventories.md)
   collects complete bounded official advertisements for all six repositories,
   including 48,949 Kotlin tags. Both full native phases, packet verification and
   cleanup passed on the hardened transport; the four-page tag bound is removed.
   Unsupported tag names and published release records remain explicit catalog
   gaps. Continue automated interpretation from official publication evidence and
   remaining impact/security provenance coverage; keep manual assessment gated
   and adoption/retirement decisions separate.
   The [historical name slice](evidence/2026-12-03-historical-release-names.md)
   classifies 48 published names and 42,447 historical tag names using bounded
   official corroboration. Three published names and 1,330 unknown tags remain;
   3,837 same/newer inferred leads stay explicitly blocked with full raw membership
   retained. Both native phases, packet verification and cleanup passed. Continue
   automated publication/source-identity binding and remaining interpretation,
   actual-code and security/provenance coverage. Naming inference grants no
   canonical identity, publication age, adoption or retirement authority.
   The [source identity slice](evidence/2026-12-03-release-source-identities.md)
   binds exact canonical publication/tag/commit identities and refuses ambiguous
   or moved sources. A fresh Metro confirmation passes both native phases and
   packet verification; source Git transport, catalog and broader provenance
   remain incomplete. Preserve the separate RC2 missing-cache observation:
   automate infrastructure-versus-candidate failure attribution before using
   its raw regression/reject label as a dependency conclusion. Required YouTrack
   HTTP 406 responses also need provider-protocol recovery through automation.
   Keep manual release assessment gated and all adoption/retirement decisions
   separate.
   The [protocol/attribution slice](evidence/2026-12-04-assessment-protocol-attribution.md)
   now collects both required YouTrack snapshots and reinterprets the verified
   historical cache log as infrastructure/inconclusive, preserving its old packet.
   The fresh full run passes the baseline and rejects the exporter-only RC2
   proposal at the existing matching-version guard. Automate coordinated
   compiler/exporter candidate preparation before qualifying that tuple; retain
   primary-document history, unsupported formats, catalog and broader provenance
   work. No release-wide regression or adoption/retirement conclusion is implied.
   The [coordinated Kotlin slice](evidence/2026-12-05-coordinated-kotlin-candidates.md)
   now prepares all nine compiler selections and three exporter companions as
   one source-bound patch, refusing unsupported/mixed declarations before native
   allocation. One focused full run passes both native phases, packet verification
   and cleanup without changing default scheduled rotation. Advisory requests
   complete for both captured query sets; upstream history/catalog, CODEOWNERS
   source interpretation and selected graph/byte provenance remain incomplete.
   Continue those automation gaps. The original exporter-only rejection retains
   its scope; no new native regression, security clearance, adoption or retirement
   decision follows from this coordinated qualification.
   The [dated primary-guide slice](evidence/2026-12-05-authority-document-history.md)
   now resolves the official guide from immutable dated trees and reaches a
   baseline history boundary, with no intervening guide changes in the selected
   interval. Identity, lineage, overflow and changed-guide applicability limits
   remain explicit. The fresh baseline passes; candidate bootstrap stops on a
   Toolchain 0.14.1 HTTP 504 before native execution, leaving qualification
   inconclusive and paired advisory collection unavailable. Preserve that
   attribution; continue catalog/publication, CODEOWNERS and graph/byte provenance
   automation. No manual investigation, adoption or retirement is authorized.
   The [Space policy slice](evidence/2026-12-05-space-review-metadata.md) now
   acquires complete endpoints and preserves ordered declarations/duplicates
   without treating reviewer labels as runtime or artifact owners. The live
   policy encounters `space_codeowners_owners_missing`; no partial structural
   credit is granted. Both native phases and paired advisory requests pass,
   with complete cleanup. Continue documented policy-syntax support, catalog
   publication/name bindings and selected graph/byte provenance automation.
   The prerequisite remains incomplete; no manual investigation, adoption,
   risk renewal or retirement follows.
   The [ownerless-record follow-up](evidence/2026-12-05-ownerless-review-records.md)
   now retains empty owner lists literally with explicit unproven policy validity
   and unevaluated routing. One fresh full run completes the bounded source-impact
   stage, both native phases, paired advisory requests and cleanup. Catalog
   publication/name bindings and selected graph/byte provenance remain incomplete.
   Continue those automation gaps; structural records grant no effective-owner,
   adoption, risk-renewal or retirement authority. Manual assessment stays gated.
   The [inspection-priority slice](evidence/2026-12-05-selected-archive-inspection.md)
   now inspects all 155 fingerprint-matched library/plugin hints per phase within
   the unchanged 768-JAR cap. Actual archive membership and manifest/capture
   bindings verify; remaining inventories are deferred explicitly. Both native
   phases and paired advisory requests pass, with complete cleanup. Continue
   catalog/publication identity, independent selected-archive ownership,
   directory-input ownership and wider graph/byte provenance automation. Priority
   grants no ownership, risk renewal, adoption or retirement authority; manual
   assessment remains gated.
   The [classifier slice](evidence/2026-12-06-classified-publications.md) now
   retains exact classified publication addresses and verifies all three captured
   native-interop classifier inputs per phase. Both native phases, paired
   advisory requests, packet verification and cleanup complete. Continue catalog
   identity, nested/local/directory input ownership and wider selected graph/byte
   provenance automation. Publication correspondence grants no complete graph,
   adoption, risk-renewal or retirement authority; manual assessment stays gated.
3. Revisit interop only through that automation: nine active entries, two
   qualified removals and six historical experiments. IOS-10 custom exporter,
   IOS-08 Swift 5 exception, IOS-02 caller-isolation profile and IOS-17 coroutine
   inheritance remain active; IOS-07/12/13/14/16 retain separate purposes.
   The Toolchain upgrade qualified no further retirement. See the
   [registry guide](interop-workarounds.md).
4. Address [compiler warning debt](compiler-warning-follow-ups.md) in small
   actual-code slices. Do not hand-edit generated output or suppress diagnostics
   to claim closure.
5. Evaluate simpler supported Shared Home UI runners through automation when
   ready (AND-03, MOB-04/05/06). Draft #99 is deliberately deferred; its extra
   build/private-metadata machinery was disproportionate and must not be adopted.
6. Review deferred copy/public interfaces and document visible feature behavior
   in small actual-code slices, with important design choices reviewed.
7. Keep physical-device/exact-OS-floor, recreation/process restoration and
   credentialed-delivery acceptance separate from development CI evidence.
8. Decide disposition of superseded pilot drafts #37/#38. The
   automated-assessment prerequisite still applies to their dependencies.

Dependency adoption, age/risk exceptions, merges, signing/delivery and workaround
retirement remain explicit human decisions. This backlog authorizes none of them.
