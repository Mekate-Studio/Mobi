## Context

See proposal.md. BuildInputs already validates actual compiler telemetry and captures plugin byte identities. AssessmentOwnership indexes observed delegated artifacts. Retained compiler traces and downloaded-file fingerprints allow a bounded stage replay after native workspace cleanup.

## Goals / Non-Goals

**Goals:** explicit ordered inputs and scopes, bounded live fingerprints, exact selected-use/owner leads and compact security coverage.

**Non-Goals:** complete implicit compiler/SDK/JDK inputs; Windows path-list support; executing artifacts; recursive cache search; new Maven resolution; source/shaded/service equivalence or adoption decisions. Historical compatibility adapters retain their original evidence semantics.

## Decisions

- Add opt-in raw arguments to the existing trace reader without changing historical default records. The assessment-specific reader classifies non-native calls from the module's executed platform settings and validates native targets against settings. Modules supporting both Android and JVM without a disambiguating producer remain incomplete.
- Preserve array order and repeated paths. Support joined/separate JVM classpath options with Unix path separators and repeated native library/native-bitcode options. Capture observed single-path friend/include forms; unfamiliar lists, argfiles or input options stay incomplete. Keep JDK/cache controls separate from library selection, with implicit inputs still unproven.
- Extend normalization only for the executor's verified private SDK copy. Hash explicit files and directories in workspace/cache/home/SDK roots before cleanup; reject symlink ancestors. Use a distinct directory digest format rather than pretending it equals the existing Gradle directory producer.
- Bound interpretation to 32 MiB, 2,048 calls, 8,192 input references and 1,024 unique inputs. Live hashing has a 30-second deadline, 256-MiB per-file, 512-MiB total and 20,000-entry limits. Metadata is checked before/after reads; overflow or drift grants no fingerprint for the affected input. No new workers or provider calls.
- Join file identities to existing validated delegated artifact references by SHA-256 and byte length. Directory, KLib and unknown owners stay explicit. Report archive intersections as observed use only; no observed match does not establish irrelevance. Recompute summaries from capture data rather than trusting stored coverage flags.
- Replay old traces against their own retained downloaded fingerprints. Deleted workspace outputs and previously unnormalized SDK paths stay gaps. The replay does not fetch missing bytes, requalify candidates or renew security evidence.

## Risks / Trade-offs

- Unknown argument grammar → named incomplete results, no guessed splitting.
- Implicit Native/JDK libraries → keep complete-classpath flags false.
- Hashing build outputs after compilation → preserve capture timing and mutation checks; do not claim a compile-time read trace.
- Different directory producer formats → no cross-format owner comparison.

## Migration Plan

Add extraction/live-filesystem contracts and capture/plugin regressions, wire compact summaries into the existing pipeline, replay both retained phases and document remaining gaps. Use the unchanged normal local and hosted gates. Manual new-release assessments remain gated.
