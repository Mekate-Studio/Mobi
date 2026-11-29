# Publication queue progress and recovery — November 29, 2026

An automated paired replay advanced beyond the first publication batch, then
resumed with a fresh HTTP client and the same bound checkpoint. Inputs came
from the retained [November 26 assessment](2026-11-26-automated-release-assessment.md).
The overall assessment prerequisite remains **incomplete**.

## Actual progress per phase

| Observation | First batch | After recovery |
| --- | ---: | ---: |
| Explicit input paths | 278 | 278 |
| Supported input leads | 260 | 260 |
| Verified inputs | 48 | 255 |
| Archive intersections with publication evidence | 32 | 37 |
| Shared publication URLs finished | 32 | 197 |
| Shared pending publications | 165 | 0 |
| Cumulative batches | 1 | 7 |

The final 255 bindings comprise 164 direct-file and 91 AAR-member matches.
All 37 scanned-archive/compiler-input intersections now have publication
correspondence. Resolver ownership, full runtime graphs, implicit inputs,
shading and native internals remain separate evidence surfaces.

The first stage completed both 195-coordinate library advisory subsets before
publication requests. Recovery made no advisory request or renewal; it retained
the original receipt timestamps. No findings were returned for that subset,
which does not clear the wider Toolchain/runtime graph or prior risk packet.
Completed publication URLs were not refetched, and the queue's creation time,
deadline and prior request reservations survived restart.

## Cost and limits

The final replay ran at 15:34:29–15:35:35 UTC in 65.646 seconds. It used 37
initial and 193 recovery requests, 230 total, with zero native workers.
Publication accounting charged 227 requests and 66,830,715 bytes; the three
initial advisory requests charged another 909 bytes. Retained response bodies
totaled 33,154,312 bytes. Thirty missing sidecars were handled using bounded
artifact bytes from the same configured registry. Four transport failures
affected five inputs; those remain unverified and are not candidate regressions.

No supported publication remains budget-deferred in this result. Eighteen
inputs still have no usable lead: fourteen cleaned outputs, three native KLib
classifier forms and one nested repackaged JAR. Old unbound SDK arguments and
implicit/owner gaps remain. Queue exhaustion means work was attempted within
its scope, not that every input or the whole assessment is complete.

The proposed normal-assessment ceiling is explicit: 384 requests and 256 MiB
charged response bodies, within the unchanged 45-minute deadline. Publication
work has eight batches of 32 publications/32 MiB, 256 cumulative requests,
128 MiB and a ten-minute wall deadline that never resets. The original outer
deadline also survives recovery. Checksums have a 4-KiB transport cap; artifact
bodies retain the 8-MiB cap. No endpoint fallback or weaker digest was used.
Standalone HTTP callers retain their 128-request default.

Recovery requires exact current source/Git/policy, the passing qualification
result, phase provenance/specifications, registry and fresh original receipts.
It rederives raw bytes with bounded reads and replacement/symlink checks.
Request reservations are persisted before transport. Invalid, expired or
mutated evidence refuses before new recovery requests; a scoped recovery result
does not rewrite or renew the original assessment packet. Raw bodies, per-input
records, checkpoints and logs remain ignored evidence.

## Evidence bindings

- Main: `16856ea80988ad7c8ebcca941aa6776fb32ca7b4` (PR #143).
- Original packet: `d663b664de12519f22638e01ff80865d409aa089d4cf1d044edaa04dc3796381`.
- Retained qualification result: `a9deab3b7efe47473782d280da406844a1bbcca83146d822569aa6748cc07e39`.
- Tested source snapshot: `d708ead82d2e112379a5273037ed42640a21aee69c7fd3ca71a7ab48e14ce2f3`.
- Stage proof: `305a974764558d35eeed37366babadf25e7289fa8e4ea0edd44e842340265c72`.
- Proof file SHA-256: `ca603710c3ad2eb9d33473fe299bb6ebad0cb035a92a9aba6c37869a09969604`.
- Final checkpoint: `e5a0095993be676ce06c4661c7d65cbbdeef7208f7321c2439c906b0c1906c0c`.
- Baseline recovery receipt: `d9e48c11c031835d7c4db87e8ee7ed8057ef3f61c00bfa2086d18beda9737f13`.
- Candidate recovery receipt: `33407c01a0e0951a1128e018599df135df5bf598ee7ba2b77965485df833673b`.

Original packet/native/phase/input identities, proof, source/index and response
bodies were verified before adding this record. Originals were not modified.
Sixteen queue/recovery contracts cover interruption, limits, leases, exact
bindings, original deadlines, timestamp preservation and mutation after initial
validation. Normal full local/hosted receipts are recorded on the implementation
PR. This stage grants no adoption, retirement, old packet renewal or device/
delivery acceptance. Manual new-release assessment remains gated.
