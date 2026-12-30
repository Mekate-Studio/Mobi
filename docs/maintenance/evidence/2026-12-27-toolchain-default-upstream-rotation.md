# Historical Toolchain evidence in the default rotation

Run `b4682da8968267b6645f411c1a1f3ee4` used the ordinary six-family
`assess-releases --rotation-fixture` path. Its disposable checkout started
from `e9c2a73115854e76ce5221ba56aba06404f6da99` and restored the exact
0.13.0 wrapper files from the historical adoption commit. The inventory
selected that baseline and the rotation placed Toolchain first. This run
qualified upstream publication and source evidence.

| Version | Evidence | Result |
| --- | --- | --- |
| 0.14.0 | Retained official GitHub publication, tag, commit and endpoint trees | Bound from 0.13.0. Diverged endpoints, 986 changed paths. |
| 0.14.1 | Retained official GitHub publication, tag, commit and endpoint trees | Bound from 0.13.0. Diverged endpoints, 987 changed paths. |
| 0.14.0-RC1 | Controlled published prerelease | Bound its catalog record, advertised tag, resolved commit and interval. |
| 0.14.0-RC2 | Controlled moved tag | Refused before requesting its comparison. |
| 0.14.0-dev-4632 | Historical Maven listing | Refused publication and interval credit. |

The official responses came from the
[historical Toolchain interval packet](2026-12-27-toolchain-historical-interval.md).
The rotation seals its reference to that packet, checks the original
response digests, and reruns the stable bindings through the current
ledger. The scoped catalog pages and the RC records are fixture data.
The retained official GitHub catalog lists stable releases. The retained
Maven catalog also lists development builds. GitHub publication and
source-tag evidence are required to bind a release interval.

The coordinator was interrupted after persisting an official comparison
response. It resumed under the same run ID and deadline, reusing all 31
completed receipts. The ledger advanced from 32 to **42 of 384 requests**
and from 8,193,140 to **8,333,749 of 268,435,456 bytes**. The intentionally
missing Maven companion response kept its reservation. Changing the
fixture caused resume to refuse with the report and ledger intact.
Verification also refused a missing body, changed body, stale receipts,
and a changed derived interval with a recomputed packet digest. The
restored packet verified at
`ae1f111c7b25d624cfcc405c14665f49bcced9d4882186a2bbab690693ad76bc`.

The deliberate refusal cases leave the assessment incomplete. This
establishes historical stable and controlled prerelease behavior in the
default rotation. Fresh catalog-wide provider coverage remains open.
