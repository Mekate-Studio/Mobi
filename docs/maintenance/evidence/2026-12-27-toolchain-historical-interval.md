# Live historical Toolchain publication and source intervals

The CLI read the exact Toolchain 0.13.0, 0.14.0 and 0.14.1 publications
from JetBrains' GitHub repository. It matched their tags, canonical URLs and
publication dates to Mobi's tracked pins and sealed the current release notes
and response digests. The 0.14.1 response matched its pinned digest. The
0.13.0 and 0.14.0 response digests differ from their older captures. The
packet preserves both digests for each release.

| Release | GitHub release ID | Resolved commit | Verified tree entries excluding directories |
| --- | ---: | --- | ---: |
| 0.13.0 | 400239551 | `abc7a5f7579e9ef267107782048c76777f0bf932` | 4,930 |
| 0.14.0 | 432981181 | `95a158010b0afe7cda88251a9f1357dbeb731fac` | 5,239 |
| 0.14.1 | 451706225 | `f53674bce744f0b5e9ff235110dcc1d565d2c114` | 5,239 |

For each pair the report binds the comparison's base and head commit and
the exact endpoint tree objects. It recomputes each tree and subtree ID
from Git paths, object IDs and modes before deriving the changed-path set.
The packet seals the digest of that set. Counts are endpoint paths with
different identities, including both paths of a rename.

| Interval | Git relation | Commits only at baseline | Commits only at candidate | Changed endpoint paths |
| --- | --- | ---: | ---: | ---: |
| 0.13.0 → 0.14.1 | Diverged | 2 | 304 | 987 |
| 0.13.0 → 0.14.0 | Diverged | 2 | 300 | 986 |
| 0.14.0 → 0.14.1 | Ahead | 0 | 4 | 6 |

Both comparisons from 0.13.0 share merge base
`a9e09ef3dbb009914ac5255db5f201d5c42808f3`. An initial run exposed that
the checker required linear ancestry, so it left those two intervals
incomplete. That run remains recorded and used 16 requests and 8,135,331
bytes. The corrected checker records the two-sided relation and derives the
complete endpoint change set for each pair.

The final run started in a disposable checkout at
`e9c2a73115854e76ce5221ba56aba06404f6da99`. The coordinator was killed after
it stored the first tree response. Resume reused all four captured responses
and kept the run ID, deadline and ledger. The verified packet spent **18
of 384 requests** and **8,163,812 of 268,435,456 bytes**. Across the two
attempts the task spent 34 requests and 16,299,143 bytes. All acquisitions
were authenticated reads of the three exact pinned releases and their source.

Run `ae29531db70b369a87b008c4a1437e4e` and packet digest
`02376a0bf58ca5f9c9a0b92868b1e142ec3222d5897849640d15d89576c32716`
are retained under ignored `.maintenance/toolchain-history-final/`. Packet
verification replayed the captured responses offline. It rejected a changed
tree response and accepted the restored bytes without changing the provider
ledger. The assessment contract suite passed. The completed scope is the
historical publication and file-identity comparison. Catalog-wide evidence,
source-level applicability and candidate qualification remain open.
