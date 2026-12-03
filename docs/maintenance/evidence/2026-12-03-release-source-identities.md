# Release source identities — December 3, 2026

The assessor now connects canonical publication records to their exact captured
tag advertisements and independently resolved commits. It rejects missing tags,
conflicting aliases/publications and moved or cross-bound identities before
source comparison. The [implementation guide](../release-assessment.md#release-source-identity)
records the distinction between advertised objects and verified commits.

## Observed bindings

All six declared baselines and six newer published rows have advertised source
bindings. Two Kotlin rows and four Metro rows retain exact publication identities;
the 53 Maven-only Toolchain rows remain incomplete. These catalog bindings alone
are not commit verification or publication-byte correspondence.

The fresh Kotlin RC2 and Metro runs independently resolved both interval endpoints
through explicit `refs/tags/<tag>` references and matched their captured
advertisements. Both interval files retain `verified_against_advertisement`.
The Kotlin source interval collected successfully. The Metro comparison needed
exact Git fallback; that transport failed, so its source interval remains
incomplete even though the endpoint identities agreed. No substitute source or
automatic transport retry was used.

Aliases are bounded to 16 per binding, with full membership count/digest retained
on overflow. Annotation objects and peeled targets stay separate until commit
resolution agrees. The actual unpaginated GitHub compare schema supplies endpoint
checks; inconsistent summaries use the existing bounded Git fallback. This adds
no acquisition or schedule. Raw metadata and logs remain ignored evidence.

## Qualification and retained failures

The confirmation run passed static quality, all 30 pinned suites, Android/shared
tests, the iOS PullRequest plan and both Debug builds in both phases. Owned
workspaces were removed. The focused assessment suite has 62 contracts; the
24 source-format contracts also pass through the identity gate.

Earlier attempts remain separate:

- The first run exposed HTTP 422 for the abbreviated tag-reference namespace.
  Its ownership-verified baseline worker was stopped; the result is inconclusive,
  the candidate unattempted and cleanup complete. One protocol request against
  the already adopted Metro baseline confirmed the corrected full reference.
- Normal history rotation then selected Kotlin `2.5.0-RC2`. Its baseline passed;
  candidate Android testing stopped on a missing Gradle cache `cp_init` path.
  Cleanup completed. The raw runner labeled this `candidate_regression` and
  `reject`; that cache-path failure does not establish a dependency regression.
  Preserve the observation and automate infrastructure-versus-candidate failure
  attribution before using such a label as a dependency conclusion. Its Kotlin
  authority collection also retained HTTP 406 for both required YouTrack issues.
- One further fresh run used normal history rotation and qualified Metro
  `1.6.0`. Its passing native result does not clear or reattribute the RC2
  failure, nor establish source/artifact equivalence.

No guard, dependency selection, ceiling, hook or workflow was relaxed. No manual
new-release investigation, adoption, exception or workaround retirement occurred.

## Cost and remaining blockers

The confirmation ran from 20:34:28 to 21:12:20 UTC, about 37m52s, using 358/384
logical official acquisitions. The earlier attempts used 21 acquisitions in
about 2m48s and 29 in about 24m26s. One adopted-baseline protocol probe was
additional; the retained-metadata replay issued no requests. Existing byte,
deadline, concurrency and cleanup limits remain.

The confirmation retains 58 HTTP 404 responses and four network failures.
Both named advisory sets completed 633 queries and report 64 findings each:
32 Moderate, 29 High and three Critical. Broader security/provenance remains
incomplete; no safe finding delta or retained risk-approval reuse is established.
Unassigned archives, implicit/complete classpaths, publication bytes, shading
and delegated-configuration conditions remain open.

Kotlin's inventory accounts for 48,968 tags, including 1,330 unknown names and
3,843 same/newer inferred build leads still blocked. Three published names
remain unresolved. Source transport/format gaps and unsupported or missing
patches keep impact incomplete. Publication/source coverage, actual-code
ownership, provider protocol failures and infrastructure attribution still need
automation. Manual new-release assessment remains gated. Device/exact-OS-floor,
restoration, Shared Home UI and credentialed delivery acceptance remain separate.

## Bindings

- Confirmation assessment: `33f5c44599f803ecef28d9b4ca31cfe3`.
- Qualification: `ca9e97e304ac6a2f42b80d2090300327`.
- Packet: `5045c1f37d6ac6943aae945066367f50d807deacf6f716508e1fbc8f46aad5d3`.
- Frozen source: `690aa2dc656400734b1500c38d99eed2545e92674b3a97577b00cc2953250061`.
- Kotlin RC2 assessment: `61017cfec0137fe1480e9e2b8d2913f3`.
- Kotlin RC2 packet: `edd24946b0a41193e40a83152fc50c64685eb7d2b242b10402c3baf8dcd2ca10`.
- Initial diagnostic assessment: `004d4f3c80f7c2a7896868ad793dc768`.

The confirmation packet verified at 21:13:39 UTC with no integrity/freshness
reasons and assessment state `incomplete`. The RC2 packet also verified as
incomplete before this note. These source bindings precede result-note/checklist
updates and grant no adoption approval for a later head.
