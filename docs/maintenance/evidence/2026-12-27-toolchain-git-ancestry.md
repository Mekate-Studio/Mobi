# Historical Toolchain Git ancestry fallback

The default rotation replayed the two unresolved GitHub comparisons from the
[stable notes assessment](2026-12-27-toolchain-stable-notes.md). Each pair
again returned HTTP 404 from the compare endpoint. The fallback retrieved
the Git parent records for the exact tag commits through GitHub's paginated
commit endpoint. It checked the endpoint tree identities and required a
complete reachable graph from each head through its roots. The process
bounds each endpoint to 32 pages of 100 commits, with at most 2 MiB per
page, all charged to the normal assessment ledger.

| Tag pair | Reachable commits by endpoint | Shared commits | Endpoint tree changes |
| --- | ---: | ---: | ---: |
| 0.1.0 → 0.1.1 | 1,134 and 1 | 0 | 294 paths |
| 0.1.4 → 0.2.0 | 43 and 372 | 0 | 1,249 paths |

Both pairs have unrelated histories. The packet seals the root sets, parent
graphs and exact tree deltas. An independent native Git check reconstructed
the endpoint tree objects from the retained responses and produced the same
two path counts and delta digests with `git diff-tree`.

A controlled network failure paused the run at the first page of the 0.2.0
ancestry after **65 requests**. Resume refused a changed sealed tag
advertisement without altering the checkpoint. Restoring it preserved the
run ID, deadline, receipt prefix and budget. The verified packet used
**74 of 384 requests** and **11,611,996 of 268,435,456 bytes**, including
50 official HTTPS receipts.

Offline controls refused a moved tag, incomplete parent history, a wrong
endpoint tree, a forged ancestry result, a missing response, and stale
receipts. These controls spent zero additional provider requests. The
restored packet verified again.

Run `85f018dda6b81365fa9fe0e243797588` sealed packet
`0f256a1ef5dacfa555d13c2dfca744510e48a3813eb6afc6bb7067c76cb254e4`.
The historical assessment remains incomplete because all six release notes
are still missing. The fallback closes the two ancestry gaps within the
historical scope.
