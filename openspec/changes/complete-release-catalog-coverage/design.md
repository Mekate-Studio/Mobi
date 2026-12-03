# Design

## Context

See proposal.md. The assessment already has one bounded HTTP evidence ledger and isolated Git commands. The ledger currently charges at most 384 acquisitions and retains response bodies under ignored run storage.

## Goals / Non-Goals

Establish complete tag advertisement coverage with conservative interpretation. No tag-order age inference, new version adoption, legacy-name equivalence guesses or manual release assessment.

## Decisions

- Use official HTTPS `git ls-remote --tags` through the existing isolated Git launcher. Initialize an empty template-free Git directory and address it explicitly so nested TMPDIR storage cannot discover parent repository configuration. Retain peeled annotated targets separately from tag objects; resolve chosen candidate commits with the existing official commit endpoint. Increasing API pages would consume the shared request allowance and still arbitrarily truncate large repositories.
- Share the assessment evidence ledger, per-run cache and aggregate byte/deadline limits. Charge each inventory as one logical acquisition; Git negotiation is bounded to one redirect-free HTTPS session, no retries, 30 seconds, 8 MiB stdout/stderr per file and 150,000 advertised records. No object fetch or credentials. The first automated attempt retained 97,566 Kotlin advertisement records within 8 MiB; the corrected 150,000-record parser ceiling accommodates that evidence without raising acquisition budgets. All temporary transport storage is removed.
- Retain the raw advertisement as ignored digest-bound evidence and expose compact counts. Unknown names remain blockers; no repository-specific historical allowlist is introduced.
- Filter recognized historical versions before publication metadata checks. Unknown actual release names and malformed newer records retain conservative failures. Existing release API pagination and Maven bounds stay in force.

## Risks / Trade-offs

- Public Git transport can fail independently of API access → explicit incomplete gap, no fallback or authentication expansion.
- Successful complete advertisement still includes unsupported historical/source tags → retain interpretation gaps and do not claim the automation prerequisite complete.
- Mutable upstream refs can change during acquisition → evidence is an acquisition-time snapshot, with existing freshness checks and independent immutable candidate resolution.

## Migration Plan

Run contracts, the full automated local assessment, packet verification and cleanup inspection, then normal native hook and hosted gates in one implementation PR. Revert the PR to roll back. Human merge and adoption decisions stay separate.
