## Context

The previous packet retained 60 Toolchain Maven leads without canonical
publication identity. The existing publication resume command handles selected
artifact bytes after native qualification. Catalog recovery has distinct inputs.

## Goals / Non-Goals

- Use the exact official Toolchain coordinate and repository.
- Keep publication and source evidence separate from candidate approval or
  assertions about delivered bytes.
- Preserve the existing release catalog and qualification flow.

## Decisions

- Try up to four version leads per assessment. Prioritize exact advertised tags,
  then newest versions within each group. Show the total
  deferred count and each attempted version. Both possible calls per lead use
  the existing shared provider transport, response limits and deadline.
- For a canonical advertised tag with no release record in the catalog, request
  the exact release by tag. Check notes, publication time, release identity,
  catalog record conflicts and advertised object agreement before recovery.
- For a Maven-only lead, validate the POM's direct coordinate and exact version.
  Only explicit immutable SCM revisions for the declared repository may be
  resolved. The POM path provides no release date, notes or artifact proof.
- Preserve original provider failures and all unresolved gaps. Reuse the
  existing native validation and report verifier.

## Risks / Trade-offs

The bounded batch leaves older leads deferred. Provider transport and artifact
metadata may supply no usable source evidence. Resolution of a revision
declared by the registry is a narrower observation than a verified release tag.

## Migration Plan

Verify the positive and refusal contracts and replay digested retained catalog
data. Run the existing full assessor to measure actual provider outcomes, then
pass local and hosted validation. Revert the implementation PR for rollback.
