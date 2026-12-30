# Historical Toolchain publisher notes search

The default rotation searched for official notes for Toolchain's six
historical stable Amper releases, 0.1.0 through 0.1.4 and 0.2.0. The search
used the previously sealed release IDs and tag revisions. It checked the
JetBrains Amper and Kotlin blog archive endpoints for October 2023 through
May 2024, three historical publisher article URLs, and relevant documentation
in two pinned repository snapshots from March and May 2024. The later
snapshots supplied documentation context for the six exact versions.

The [February 2024 JetBrains update](https://blog.jetbrains.com/amper/2024/02/amper-update-february-2024/)
explicitly identifies the Amper 0.2.0 release in its introduction and
describes the changes. The replay binds the article dated 2024-02-12 to
GitHub release ID `334351462` and tag commit
`a389533a04489b6ee5d45c98d2f50d205ee0647d`. It seals the article URL,
publication date, raw response digest, and extracted notes digest.

| Version | Notes outcome |
| --- | --- |
| 0.2.0 | Exact official release announcement matched |
| 0.1.0–0.1.4 | No exact match in the bounded search. All five gaps remain blocking. |

Both blog archive routes and the checked November launch URL returned 404.
The May article and pinned repository documents provided no matching notes
for the remaining versions. Those results describe the bounded sources in
this packet. Both previously resolved Git ancestry comparisons still verify.

An injected failure paused the run during the Kotlin blog archive lookup,
at 44 requests. Resume refused a changed sealed tag advertisement, then
reused the original receipts and deadline after restoration. The completed
acquisition used **87 of 384 requests** and **20,594,103 of 268,435,456 bytes**
with 61 official HTTPS receipts.

The first parser expected an HTML `article` element. The publisher page
puts its primary content in a dedicated section and names the exact release
in prose. The corrected parser replays the already captured article
offline. It binds the notes result to the original packet and provider
ledger and spends zero additional requests. Controls accepted an exact
heading and explicit release introduction, and refused near-version and
prerelease text, code-only references, ambiguous notes, a wrong canonical
URL, a missing or changed article and stale receipts.

Run `f1498ece9faa19dd0433ae01971a27c3` retains acquisition packet
`74ac042b3bd130acd740ba426a9d83e65e1d7cce706fde718daf4a79c3473c48`.
The offline notes review sealed
`02303278adcbd59962a72d8ac7af5bb3cb635778d66e8821ad21ba40363cf2ed`
against that same ledger. MNT-01 remains incomplete.
