## Decisions

Check the compiler only on the reserved priority descriptor after the utility
and exporter byte proofs agree for that checkout. Require its exact dev listing.
Use the same archive metadata, exact sizes, JAR header and full SHA-256
comparison. Missing prerequisites and provider or identity errors stay incomplete.

Only the exact versioned compiler content routes receive the 56 MiB per-copy
cap and twenty-second read budget. Archive metadata keeps its existing bounds.
The compiler comparison adds at most four physical requests including the
optional signed registry hop. Bounds remain 384 requests and 256 MiB across
the assessment. Store retained bytes in the existing evidence directory and
replay them with the same validators.

The result covers the sampled coordinate, version and checkout. Canonical
publication, selected-input and adoption checks retain their own requirements.

## Verification

Run the contract suite, verify the prior packet with the extended reader,
and qualify a fresh assessment with compiler replay and measured provider costs.
