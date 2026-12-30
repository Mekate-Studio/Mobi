# Historical Amper launch-era notes search

The default rotation searched for exact publisher notes for Amper 0.1.0
through 0.1.4. It used the five verified tag trees, their README and usage
documents, and JetBrains publisher indexes scoped to October 2023 through
January 2024. The February 2024 0.2.0 announcement served as the positive
control. It matched release ID `334351462` and tag commit
`a389533a04489b6ee5d45c98d2f50d205ee0647d`. The control response was
acquired once and reused after resume. [Positive control](https://blog.jetbrains.com/amper/2024/02/amper-update-february-2024/)

The Amper sitemap led to the December update. That article describes changes
across several early updates without identifying their individual versions.
It links to the original November 9 launch announcement. The continuation
followed that exact link from the sealed December article and verified the
November page's canonical URL, date, and body. The launch announcement
introduces Amper without assigning the announcement's changes to one of the
five exact versions. Two dated archive routes and the alternate sitemap
returned HTTP 301. The tested November product-blog URL returned HTTP 404.
[December update](https://blog.jetbrains.com/amper/2023/12/amper-update-december-2023/) ·
[November launch announcement](https://blog.jetbrains.com/blog/2023/11/09/amper-improving-the-build-tooling-user-experience/)

| Versions | Disposition |
| --- | --- |
| 0.1.0–0.1.4 | Exact publisher notes unavailable in the checked sources. All five gaps remain blocking. |
| 0.2.0 | Official notes match verified under the exact release and tag. |

The default rotation paused at the publisher sitemap with 44 requests
charged. Resume refused a changed sealed tag advertisement, then completed
at 89 requests after it was restored. The launch-announcement continuation
inherited the ledger, receipt prefix, and deadline. It paused at 90 requests
on a controlled failure at the discovered link and refused a changed
checkpoint counter before succeeding on resume. The final cumulative charge
was **91 of 384 requests** and **21,564,582 of 268,435,456 bytes**.

Offline controls accepted an exact launch statement and refused an adjacent
version, a prerelease, ambiguous release statements, a code-only reference,
off-scope links, missing or changed article bytes, and stale evidence.
Verification reproduced both results after restoring the original evidence
and spent zero additional provider requests.

Run `d92bcf016b2375bdddcf34ec67e63980` sealed the default packet
`a4ca7f9e2dba31ef700c42f8d230f92a744d9bf93c59a4d45937160d1d8d0155`.
Its linked-announcement continuation sealed
`1541fc732275d61a481e6fab07987ba78459eeb6cafd519588d88c4601c1c144`
on the same run and ledger. MNT-01 remains incomplete.
