# Design

## Context

See proposal.md. The direct-target rule supplies bounded naming-only evidence from complete advertisements and a bound Kotlin publication model. Its exact witnesses can calibrate a declared grammar within one historical namespace; the generic semantic version parser and canonical source binder remain separate.

## Goals / Non-Goals

Cover supported historical variants without per-tag exceptions or new provider collection. Do not generalize to another namespace or unknown grammar, infer source commits/versions from annotation identities, waive publication contradictions or relax the existing prerequisite.

## Decisions

- Reuse the existing exact published short-name model only as namespace evidence, preserving record hashes and an explicit witness kind. No omitted patch/ordinal gains release authority.
- Put explicit grammar/model behavior in a focused repo-owned module. Models are keyed by grammar plus numeric major/minor and need two distinct advertised targets from direct classifications. Pick bounded examples from distinct targets so independence is reviewable; hash full membership.
- Keep direct and inferred classifications disjoint. Both require an older namespace; known-target conflicts and any unresolved publication at a target veto inference. Unsupported families and namespaces with insufficient evidence remain unknown.
- Cap eligible models at 16, retain at most the existing four examples per list and refuse all family inference on overflow. Preserve complete raw accounting and existing provider/time/byte/concurrency bounds. Include the model limit in packet bounds.
- Reuse the assessor, report and schedule. Add one focused contract suite to the normal contract entry point; no new CLI or private service is needed.

## Risks / Trade-offs

- A coincident pair becomes a broad version claim → exact namespace/grammar scope and naming-only authority.
- Aliases or annotations inflate proof count → distinct peeled/direct targets, not tag count.
- A calibrated family hides conflicting evidence → target-wide publication and known-namespace vetoes tested before inference.
- Model growth increases report cost → fixed model/examples cap plus full hashes, no raw inventory commits.

## Migration Plan

Pass the focused and existing catalog controls, all pinned suites/static/OpenSpec and a digest-checked retained replay. Freeze source for one fresh full automated run, verify packet/native results/cleanup before result-note edits, then pass the normal full native hook and hosted CI in one implementation PR. Revert that PR for rollback. Leave merge, adoption, exceptions and retirement to the maintainer.
