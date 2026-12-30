# Discovery without the local Renovate installation

A clean disposable checkout started from `e9c2a73115854e76ce5221ba56aba06404f6da99`.
The rehearsal moved its `renovate.json` out of the checkout and left the
maintenance tool store uninstalled. Commands ran with the verified Ruby
runtime and a PATH with no Renovate executable. The pre-change `discover`
command refused to run because the pinned maintenance tools were missing.

Default `discover` and `just deps` now read the same repo-owned declarations
as `assess-releases --inventory-only`. The queue retains declaration IDs
alongside its grouped member view. A read-only shadow compared those results
with the sealed Renovate 44.93.5 inventory using its recorded configuration.
Only the absent checkout config was exempt from source hash comparison.

| Manager | Retained | Matched |
| --- | ---: | ---: |
| GitHub Actions | 138 | 138 |
| Module Maven | 26 | 26 |
| Swift | 5 | 5 |
| Bundler | 1 | 1 |
| Ruby version | 1 | 1 |
| Dockerfile | 1 | 1 |
| npm | 1 | 1 |
| Total | **173** | **173** |

Discovery, inventory and the queue covered the same **176 local occurrences**.
The three additional entries were the two `ubuntu-slim` runner labels and
one implicit Ruby selector already recorded in the pinned shadow comparison.
The queue covered all occurrences across 20 groups. For all 173 retained rows
it reproduced the local grouping recorded in that comparison, including the
separate runner, Java and Ruby review groups. The retained shadow documents
where local group policy differs from Renovate.

Controlled npm manifests under all eight retained exclusion patterns left the
inventories, queue groups and gap list unchanged. The same manifest in a
visible directory added one declaration. The shadow refused that changed
dependency input. The explicit `discover --with-renovate` path also refused
the missing tools as expected.

```bash
./scripts/dev/dependency_updates.sh shadow-renovate --without-renovate \
  .maintenance/renovate-baseline/inventory.json
```

The retained inventory SHA-256 was
`65d3adecc8763f19c6f54dc1a355ec65e4764dc55dcf43067f02beec85223670`.
Raw evidence stays in ignored `.maintenance/renovate-independent-proof/`.
This rehearsal establishes local declaration and queue parity. Hosted
behavior and release qualification retain their separate evidence and
approval requirements.
