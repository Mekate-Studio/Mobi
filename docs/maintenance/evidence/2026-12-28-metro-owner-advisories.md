# Metro owner-based advisory replay

The Metro 1.5.0 → 1.6.1 replay regenerated both advisory plans from the
captured graphs, observed Swift lock pins, reviewed bootstrap attribution,
and the verified classpath and embedded proofs. The added owner bindings
identified 244 Maven queries per phase through selected compiler libraries,
Swift exporter compile and runtime libraries, compiler plugins, embedded
members, and the publishers providing verified overlays.

| Replayed evidence | Baseline | Candidate |
| --- | ---: | ---: |
| Advisory queries | 1,042 | 1,042 |
| Queries with verified owner bindings | 244 | 244 |
| Advisory IDs | 99 | 99 |

The phases shared 1,037 queries and had five phase-specific queries each.
The regenerated sets added no queries. All 1,047 distinct query responses
and their finding records were still fresh. Replay verified the original OSV
batch bodies and query positions, and reproduced the delta of 99 retained,
zero introduced, and zero resolved advisory IDs.

The coordinator was killed after recording the regenerated query plans and
the same-ledger checkpoint. A changed query plan and a changed retained OSV
body were refused. Resume completed the finding comparison, and a repeat
invocation verified the result. The ledger kept run ID
`df3e17f2f337260aaf626b8924ff8494`, its original deadline, and **40 of 384
requests and 12,600,727 of 268,435,456 bytes**. The replay added no requests
or bytes.

A controlled in-memory provider confirmed incremental behavior. The reader
reused a fresh query and its advisory record, requested one new and one
stale query together, and fetched the single new advisory record.

[Metro embedded-content ownership replay](2026-12-28-metro-embedded-ownership.md)
