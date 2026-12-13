# Fresh publication checksum reuse

An offline replay rebuilt both sets of publication requirements from the
sealed native provenance and compiler traces. It validated 78 direct
checksum bodies from one previous local assessment and held the provider
request allowance at zero for both replay cases.

| Replay clock | Reused checksums | Baseline matches | Candidate matches |
| --- | ---: | ---: | ---: |
| Within the source receipts' original freshness window | 77 | 77 | 77 |
| At the later Kotlin assessment after expiry | 0 | 0 | 0 |

Reuse preserved the original retrieval times and source packet identity.
The fresh replay left 133 publications pending and made zero network requests.
At the later checkpoint, the available prior receipts were expired under the
24-hour policy. The replay grants no fresh assessment or advisory coverage.

- Checksum source and earlier phase packet `bdb16db981923071ebea02f68c98593ee5dfba85392bca9e2e2b0bd104db11c2`.
- Later phase packet `903f0f777017ef2cf821afa03b63d163d70b40c7871ad2389a8138c2daaf77c5`.
