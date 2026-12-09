## Context

Kotlin's upstream documentation describes the dev registry for the Swift export
tuple and the bootstrap registry for the compiler. Four exact JetBrains metadata
requests cover these documented coordinate scopes.

## Decisions

Use exact version spelling after removing the literal build-tag prefix. Keep
the dev and bootstrap scopes and full membership hashes in the packet. A
failed or capped listing leaves coverage unavailable for unmatched names.

Probe one POM per lead for up to three of the newest exact matches. Only an
exact coordinate and immutable SCM claim for the official source repository
can be compared with the advertised Git target. An exact tag commit from the
independent API must match both before receiving source corroboration.

Allow one signed redirect for an exact dev descriptor to the observed delivery
host and exact path. Charge both requests and omit the signed query from receipts.
The current shared provider deadline and budget still apply. Keep the results attached
to the blocked build group. Missing names in checked listings carry no
source-only classification. The catalog retains canonical publication, byte
provenance and qualification gaps.

## Verification

Exercise positive and refusal cases, a retained replay and a fresh automated
assessment on the staged source.
