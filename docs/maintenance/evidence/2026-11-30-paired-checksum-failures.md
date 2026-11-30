# Paired missing-checksum collection — November 30, 2026

The full automated assessment after PR #145 passed baseline and candidate
qualification and cleanup, but remained incomplete. Its 384-request ceiling
left six optional candidate checksum lookups unattempted. All six URLs already
had baseline 404s; another 22 missing URLs had been requested twice.

This correction shares actual matching GET 404 receipts within one collection.
Both affected phase rows remain incomplete and retain the original failure and
timestamp in `provider_failure`. Other errors are not cached. Successful bytes
still compare each phase's own identity; later collections retry missing URLs.
The table is bounded by the existing 32-claim limit per phase and is discarded
with the collection. No HTTP-wide or persisted negative cache was introduced.

## Bounded replay

The replay used exactly the 32 already recorded claims per phase, through the
production paired collector and a fresh bounded HTTP client. The bound original
publication accounting left 53 requests and 173,878,341 bytes. Those remained
the replay ceilings, with a 120-second deadline and zero native workers.

At 16:36:43–16:36:53 UTC the replay used 32 requests, charged 114,944 bytes and
finished in 9.916 seconds. Both phases retained four published-checksum matches
and 28 missing results. Each missing URL was requested once, with the same
original failure receipt on both rows. There were no request- or byte-budget
failures. This removes repeated work; it does not verify the absent bytes.

Bound original advisory query/finding packets were reinterpreted without new
advisory requests or timestamp changes; both retained their original complete
advisory result and 64 findings. Neither advisory nor native evidence was
renewed. The original finding comparison remains incomplete. This replay does
not reconstruct claims beyond the original 32-reference cap or clear the full
packet's `maven_reference_budget`, impact, catalog or wider provenance gaps.
The assessment prerequisite remains incomplete; manual new-release assessment
remains gated.

## Evidence and validation

- Main: `28815e63084dbf9450008c9b3dd606c213bbb856` (PR #145).
- Original packet: `1b8d9154583b5532af5b2ee2f5e7492e0250e69fc6ba296ad34f58babbb472d0`.
- Original report file: `8dce41a69e4bb898ace4013d5b03d6bc947c9452cc3e38eceb1e148fd1738b45`.
- Baseline receipt: `35b851e7111dd3842dca53297b6198133e65f694b9bad4ce09b5ec943ea8bf92`.
- Candidate receipt: `94160ad42cf6e3fd2f3a08732d7d47385b3d6259f8cb3276e9a5854a3379329b`.
- Replay source: `9f99e77fc9ee1fb564288d6b76177edff36271ed27895a932a03ac36c07c640f`.
- Replay index: `b775a5df4c01bdbaa077e8da3b449ee639a1e822c5ba07a50c8765f5697e3bf9`.
- Replay proof: `16e7293a47c4790f92124d8ef37e025bf79bdea9a5828495e6758d10d29ddd19`.
- Proof file: `ddc4f5c1a4c52aa99a97e4e7c509a4f798c668cd26e8234069a5b2a03d6ccb5a`.

Original packet/native/phase bindings, replay source/index, proof and response
bodies were verified before adding this record. Originals remain unchanged;
raw per-claim records, bodies and logs stay ignored. Two regressions failed
before the correction. All 42 assessment contracts and 29 pinned suites passed,
including lifetime, transient-error, successful-byte, claim-cap and stale/
mismatched-receipt cases. Static quality and strict OpenSpec validation passed.
Normal full native and hosted receipts are recorded on the implementation PR.

A fresh full assessment from merged main remains necessary before any adoption
recommendation. No dependency selection, risk approval, workaround retirement,
signing, delivery or device acceptance follows from this stage result.
