# Compact publication checksum reservations

The retained Kotlin checkpoint had 42 pending publications, seven request
slots and 3,404 bytes left in the original provider budget. A standard
4,096-byte checksum reservation could no longer fit.

The replay copied the same sealed checkpoint and verified its recorded bodies
before reuse. Both runs preserved the original request, byte, batch and time
constraints. The compact run used seven simulated requests against retained
provider evidence. Four 64-byte checksums verified and three retained HTTP 404
responses consumed their 512-byte reservations. No provider requests were made.

| Paired replay outcome | Standard cap | Compact cap where needed |
| --- | ---: | ---: |
| Baseline input matches | 223 | 227 |
| Candidate input matches | 223 | 227 |
| Publications pending | 42 | 38 |
| Aggregate simulated requests charged | 377 | 384 |
| Aggregate simulated bytes charged | 268,432,052 | 268,433,844 |

The compact replay stopped at the existing request ceiling. Provider freshness
and the overall assessment remain open.

- Retained checkpoint packet `903f0f777017ef2cf821afa03b63d163d70b40c7871ad2389a8138c2daaf77c5`.
- Retained checksum receipt packet `bdb16db981923071ebea02f68c98593ee5dfba85392bca9e2e2b0bd104db11c2`.
