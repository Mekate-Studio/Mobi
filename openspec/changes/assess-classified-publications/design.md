# Design

## Context

See proposal.md. Existing leads use exact artifact/version cache directories and permit direct JAR/AAR/KLIB files, plus one unclassified AAR classes.jar layout. Three retained KLIB inputs use classifier suffixes. The queue already groups exact URLs and preserves bounded provider receipts.

## Goals / Non-Goals

Address explicit classified files without inferring their dependency graphs or runtime roles. Do not extend nested AAR-member layouts, interpret snapshots, add registry fallback or change classification/security decisions.

## Decisions

- Follow the official Maven layout for direct filenames: artifact-version[-classifier].extension. Accept only jar/aar/klib and a classifier of 1–80 ASCII bytes starting with an alphanumeric or underscore, followed by alphanumerics, underscores, dots or hyphens. Preserve existing exact version/directory, safe-path, component and snapshot checks.
- Keep the existing unclassified classes.jar AAR member layout unchanged. Classified direct AARs have their own publication address; extracted classified folders and other member paths remain unsupported.
- Retain classifier identity in leads and successful/incomplete references. Group and match by exact URL, recompute leads before acquisition and compare captured fingerprints with independent reference bytes/checksums. Component-level equality cannot transfer another URL's proof.
- Reuse existing paired/queue request, byte, retry/backoff, freshness and cleanup bounds. No old packet or queue is rebound to a changed source.

## Risks / Trade-offs

- Cache suffix mistaken for publisher ownership → keep it unverified until exact independent bytes match; graph/classpath authority remains false.
- Different classifiers collapse by component → exact-URL pair/queue controls and wrong-byte/wrong-filename tests.
- Broader tokens hide unsafe layouts → bounded ASCII subset and explicit refusal controls; no arbitrary nested-member interpretation.

## Migration Plan

Pass lead, refusal, pair and queue contracts plus a retained-input replay. Freeze source for one fresh full Kotlin-focused automated assessment using validated history, then verify actual classified reference outcomes, packet and cleanup before result-note edits. Pass all suites/static/OpenSpec, the normal full native hook and hosted CI in one implementation PR. Leave merge/adoption to the maintainer; revert the PR for rollback.
