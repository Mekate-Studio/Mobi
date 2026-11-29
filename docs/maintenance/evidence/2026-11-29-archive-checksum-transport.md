# Optional archive checksum transport — November 29, 2026

The fresh end-to-end automated assessment on main after PR #144 completed both
native phases and cleanup. It fingerprinted all 279 explicit inputs per phase,
independently verified both selected plugins and 255 library inputs, and
completed both 633-query advisory collections. The overall result remains
**incomplete**: service ownership, unsupported source/catalog formats, opaque
binaries and broader provenance/graph gaps still block a recommendation.

That run exposed 36 aggregate byte-budget refusals on optional archive checksum
URLs. The older collector omitted the existing 4-KiB transport limit, so a failed
checksum request reserved the default 8-MiB artifact allowance. This correction
passes the existing checksum limit to the existing HTTP client. Missing and
oversized checksums remain incomplete evidence; no limits or endpoints changed.

## Bounded recorded-input replay

The replay used the first 32 already recorded archive claims per phase from the
fresh packet. Its paired HTTP client was fresh: no successful response cache
from the original assessment was imported. The original bound publication
accounting left 53 requests and 173,878,383 bytes before optional checksums;
those were the replay ceilings, with a separate 120-second deadline. This is a
checksum transport check, not a fresh end-to-end assessment or advisory renewal.

At 18:46:55–18:47:12 UTC, the replay used 53 requests and charged 200,960 bytes
in 16.758 seconds, with zero native workers. Four claims matched published
checksums in each phase. The other 28 per phase remained incomplete: baseline
had 28 HTTP 404s; candidate had 21 HTTP 404s and seven request-budget refusals.
Four successful URLs were shared through the normal in-memory cache. There
were no aggregate byte-budget failures. Fresh-cache replay can conservatively
hit the unchanged request ceiling; this result does not clear that remaining
gap or justify raising limits.

The original full assessment recorded 64 advisory findings per phase (29 High,
three Critical, 32 moderate), with reachability not established. Its broader
finding comparison remains incomplete; equal observed counts do not establish
that findings were introduced or resolved. This checksum replay made no
advisory requests and renewed neither those findings nor their provenance.

## Evidence bindings and validation

- Main: `f10eee02870f1f6d0371821ce7cf7c201757e0d0` (PR #144).
- Original packet: `65a338199364eb5ca0929b0291a0998cb38ecf31c5bb0f179c58dd0c6c05f07c`.
- Original report file: `6f2a740e12a0b68a5e318a6f096f052553366114389867019b4b13df5f0dbdd9`.
- Baseline phase receipt: `640f5beb3aeee6595f2a3d012753e50ef7dd36b0b796c40ab24f75aa31e74b24`.
- Candidate phase receipt: `9fcdd21267214244f9ed9db0aaf737608fb1e2b1733cd26a87fb9bfd6f1cc35c`.
- Replay source snapshot: `b9afc98416f15d7a2957edb905b39521b1c1294c4447539f8dc3e7a6622f3c14`.
- Replay source index: `02b12cfd5d34dd6ec893cfb04f5dcd009cf60e338fee1a08f160fa62f506cfd6`.
- Replay proof: `efab8141b0175ad8d89d61941580dbbf2d339d5cf8873158f5a90c878522b802`.
- Replay proof file: `55d924fd5f996d07d5547733b4b110ab9382075bfd09631be1e275b6206463c3`.

The original packet verifier passed with assessment state incomplete. Original
report/phase hashes, replay source/index and retained response bodies were
verified before adding this record; originals were not modified. Raw bodies,
per-claim rows and logs remain ignored local evidence. Three regressions failed
before the fix and passed afterward, covering checksum-sized success,
oversized transport and paired missing-checksum/advisory ordering. All 29 pinned
contract suites passed. Normal full native and hosted receipts are recorded on
the implementation PR.

The next full automated assessment must run from merged current main and retain
all remaining gaps. No dependency selection changed. No adoption, approval
renewal, workaround retirement, device or delivery acceptance follows from this
result. Manual new-release assessment remains gated.
