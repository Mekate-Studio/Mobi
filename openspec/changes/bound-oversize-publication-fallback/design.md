## Decisions

Keep the checksum lookup independent of captured artifact size. For whole-file
fallback, reserve the largest positive captured size within the existing body
cap. This permits an in-bounds match in either phase. The scope of a verified
match still depends on the exact bytes for the individual input.

A selected AAR member can match a differently sized whole archive, so this
rule applies only to whole-file fallback. Accept existing bounded ledger
reservations during checkpoint validation.
