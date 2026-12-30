# Historical Toolchain 0.14.1 publication binding

The replay bound the adopted Toolchain **0.14.1** release, its source tag and
the exact distribution archive in one packet. GitHub release `451706225`
published `v0.14.1` at `2026-11-19T17:46:59Z`. Its release URL, ID, date and
notes matched the pinned release capture. The retained Git advertisement and
commit response agreed on `f53674bce744f0b5e9ff235110dcc1d565d2c114`.

Both adopted wrappers pin the distribution SHA-256
`39fb5f7e0bd5148a02f5519e88d78752fb04e719ddb086258ff57e94d83c0fcb`.
The retained 420,237,101-byte archive matched that digest. The two embedded
build-info JARs were byte-identical. Their `AmperBuild` class declares version
`0.14.1` and the same full source revision. The replay read the named class
constants without loading the class or extracting the distribution to disk.
This establishes the release and archive binding for those bytes. It leaves
build reproducibility and catalog-wide publication coverage open.

The packet records the original assessment run
`01e900f12c6975072e1d19e727a62b76`, the selected receipt digests and capture
times, the checkout and pin digests, and the archive and embedded member
digests. The original run had spent all **384 of 384** provider requests.
The replay spent zero requests and zero provider bytes. The selected receipts
passed the original capture-window check and are marked stale for current use.
Two invocations produced byte-identical replay packets.

Controlled copies of the original report reused its run ID and spending
totals. The CLI refused a missing commit body, a commit receipt outside the
original freshness window, and a commit response whose digest matched its
receipt but whose revision disagreed with the advertised tag. It also refused
a missing archive and changed archive bytes. A contract covers a checksum-
matched archive whose embedded revision disagrees with the source binding.
All refusals used zero new provider requests.

Raw packets and control outputs remain under ignored
`.maintenance/toolchain-publication-proof/`. The retained upstream evidence
and archive were read in place. Fresh publication and interval coverage for
other Toolchain releases, security qualification, and adoption remain separate.
