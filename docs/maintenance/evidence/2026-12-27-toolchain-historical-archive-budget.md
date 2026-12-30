# Historical Toolchain archive budget check

Run `5bba1685467951437c7954182d053890` used the default Toolchain
catalog collector for `0.14.0-dev-4632` in a disposable checkout based
on `e9c2a73115854e76ce5221ba56aba06404f6da99`. The search of local
checkout evidence, Toolchain caches and Downloads found no copy of the
requested archive.

The official build-info and GitHub commit response again agreed on
`95a158010b0afe7cda88251a9f1357dbeb731fac`. The publisher sidecar and
both wrappers agreed on SHA-256
`68d67d92984235fc757a7709110c6c220fc9686f614eb9b3d343aa24608c0c71`.
The registry's archive HEAD response advertised **420,236,651 bytes
(400.77 MiB)**. The entire assessment allows **268,435,456 bytes
(256 MiB)**. The archive check recorded
`toolchain_archive_exceeds_assessment_byte_limit` before any archive
body request.

The coordinator was interrupted after persisting the HEAD receipt.
Resume rejected a changed ledger, then reused all 11 receipts under
the same run ID and deadline after the ledger was restored. The final
charge stayed at **14 of 384 requests** and **287,609 of 268,435,456
bytes**. The charge includes three signed delivery hops for the
build-info and wrappers.

Verification refused missing, changed and stale evidence and a changed
size summary with a recomputed packet digest. The restored packet
verified at
`89807235f28401edd2f6ec2df4059589814a416ac2a0a00e26b8d55b29192df7`.
The controlled local archive test bound exact bytes and embedded source
fields, then refused missing and altered bytes. The real development
archive still requires an authorized local copy for byte verification
under the current budget.
