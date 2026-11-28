# JVM source-format stage — November 28, 2026

The source-acquisition/impact stage was exercised automatically on the frozen
endpoints retained by the [November 26 assessment](2026-11-26-automated-release-assessment.md).
It collected all 731 changed files and structurally interpreted the service
configuration and JVM API dump that previously had unsupported formats.
Impact remains **incomplete**; this stage grants no adoption or retirement.

## Actual stage result

| Format | Structural coverage | Change observations | Qualified authored references |
| --- | --- | --- | ---: |
| Java service configuration | Complete | One provider added | 0 |
| JVM API dump | Complete | 32 binary signature records added | 0 |

Zero qualified references do not prove irrelevance: build tools and selected
dependency classloaders can consume these inputs. Changed service discovery
therefore retains `service_provider_owner_unproven`. Unsupported formats and
opaque runtime binaries remain separate gaps. Both structural change types
retain the four native qualification obligations; none were retired or waived.

The run lasted 20:52:13–20:53:29 UTC. It reused the existing exact Git transport
with a 120-second deadline, 512-MiB object-store cap and 2,000-file limit. Each
endpoint text file is limited to 256 KiB and is charged against the existing
16-MiB aggregate text budget. The temporary Git store was removed successfully.
This was an acquisition/impact stage check of recorded endpoints, not a new
release investigation, repeated candidate build or current adoption packet.

## Evidence bindings

- Starting main: `cf105507ebe237fb299f8faced11b5a820aac3e2` (PR #138).
- Original packet: `d663b664de12519f22638e01ff80865d409aa089d4cf1d044edaa04dc3796381`.
- Frozen interval: `67892dfdc1fd8a678ebefa17012cec9a806a36593001000c3fb04ff6db792a1b`.
- Tested implementation snapshot: `74f784f4b43fb28029d3b31054520a6bedc13e053057f45f30546d1eba421f74`.
- Stage proof: `9e2a7cbc59e6248a796aa034b592fea0dc9ed91fc4874766603efab9e3cf2e79`.

The proof, source/index identity and stage-file hashes were verified before this
record was added. Original evidence was read without modification. Complete
endpoint text and raw facts remain in ignored maintenance storage.

## Model and limits

Service normalization follows the documented [Java ServiceLoader classpath
configuration rules](https://docs.oracle.com/en/java/javase/25/docs/api/java.base/java/util/ServiceLoader.html).
The supported identifier subset is ASCII; unfamiliar names stay incomplete.
Order is retained, comments/blank lines are normalized, and an unchanged
duplicate occurrence prevents a false membership-removal claim.

The JVM reader follows the shape of the official [Kotlin BCV API dump](https://github.com/Kotlin/binary-compatibility-validator/blob/master/api/binary-compatibility-validator.api)
and [JVM descriptors](https://docs.oracle.com/javase/specs/jvms/se25/html/jvms-4.html#jvms-4.3).
It compares class/member owners, flags and complete descriptors, preserving
overloads, constructors and fields. It is a structural reader, not an ABI
compatibility verifier. Unknown syntax, KLib dialects, invalid/missing text,
digest/mode mismatches and size limits remain explicit incomplete results.

All 24 contract suites passed, including 13 new source-format contracts, the
34 assessment contracts and four archive-scanner cases. The new contracts cover
duplicate membership, order, nested qualified references, overload changes,
malformed descriptors, full Git additions/deletions, symlinks and per-file/
aggregate text limits. Static checks and strict OpenSpec validation pass;
normal-hook and hosted results are recorded on the implementation PR.

Source roles/classpaths, dynamic service ownership, other formats and catalog
coverage remain automation work. Manual new-release assessments stay gated.
