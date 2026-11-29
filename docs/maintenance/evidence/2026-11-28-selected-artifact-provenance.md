# Selected artifact provenance stage — November 28, 2026

The new selected-byte interpretation was replayed automatically over both
retained phases of the [November 26 assessment](2026-11-26-automated-release-assessment.md).
It connects archive bytes to observed resolver components without inferring
coordinates from filenames or embedded claims. The result remains **incomplete**.

## Actual coverage

| Captured input | Baseline | Candidate |
| --- | ---: | ---: |
| Observed resolved delegated scopes | 136 | 136 |
| Distinct selected file identities | 367 | 367 |
| Scanned downloaded archives | 768 | 768 |
| Archives with a unique observed Maven owner | 79 | 79 |
| Archives without an assigned selected Maven owner | 689 | 689 |
| Selected compiler plugins / assigned Maven owners | 2 / 0 | 2 / 0 |
| Security input queries (no provider requests made) | 630 | 630 |

Each binding retains the producer/configuration digest, project, configuration
owner/name, selected variant and SHA-256 plus byte length. Selected compiler
plugin fingerprints retain their module/platform/invocation argument identities,
including when their Maven owner remains unknown. Repeated selections do not
become multiple owners; distinct components with equal bytes remain ambiguous.

These are observed resolver-byte bindings, not published Maven origin,
source reproducibility, shaded-content attribution, complete classpaths or
runtime service consumption. Existing embedded-claim, archive-count-limit,
non-JAR, uncollected configuration and AGP/transform gaps remain. No downloaded
archive was excluded as irrelevant, and no service-owner gap was cleared.

## Bounds and bindings

The replay ran at 22:08:32–22:08:33 UTC in 0.621 seconds under a 30-second
stage limit, with zero provider requests and zero native workers. Interpretation
limits are 32 MiB of input/output text, 4,096 delegated scopes, 8,192 artifact
references, 768 archives, 512 plugin artifacts and 2,048 compiler invocations.
Overflow credits no partial bindings. The existing native executor remains the
owner of build/resource deadlines; no schedules or workflow YAML were added.

- Main: `48e1030a00a34e335fab8398593c1af9477052a0` (PR #139).
- Original packet: `d663b664de12519f22638e01ff80865d409aa089d4cf1d044edaa04dc3796381`.
- Retained qualification result: `a9deab3b7efe47473782d280da406844a1bbcca83146d822569aa6748cc07e39`.
- Tested source snapshot: `c681a25818ea902589e2e40b03cc753c31c721ba2b9041cbe7a9676eb9adb3b8`.
- Stage proof: `c1746e2c1942e3c18c9d465a123997ca0f54ca35e31815bd1feb7fd399fcbdaa`.

The original packet, native result, phase evidence/provenance/graph references,
and output receipt hashes were verified. Source/index identity was verified
before this record was added. Raw scoped bindings and query origins stay in
ignored maintenance storage. This is retained-producer interpretation, not a
new release investigation, provider freshness renewal or current adoption packet.

Fourteen focused contracts pass, including ambiguous bytes, differing sizes,
conflicting claims, variants, opaque/directory inputs, plugin coverage, bounded
expansion and forged coverage flags. The normal local and hosted gate results
are recorded on the implementation PR.

Missing compiler/plugin owners, complete target classpaths, shaded/native bundle
internals, service ownership, other source formats and catalog coverage remain
automation work. Manual new-release assessments stay gated; adoption and
workaround retirement remain explicit human decisions.
