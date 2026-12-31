# Pinned dependency inventory

Slice 4 adds an inventory and evidence evaluator behind the existing `just deps`
command. It does not look up available updates by default, scan vulnerabilities,
apply dependency changes, or prove compatibility. Missing evidence remains visible.
See [validation](fourth-slice-validation.md) for measured coverage and platform limits.

## Setup and local use

Use the normal [quality-tool setup](second-slice-validation.md) first. Mobi's
front door reuses its verified Ruby runtime.

```bash
just deps > /tmp/mobi-inventory.json
./scripts/dev/dependency_updates.sh assess-releases --inventory-only
./scripts/dev/dependency_updates.sh assess-releases --queue-only --markdown
./scripts/ci/run_job.sh quality-contracts
```

Default discovery uses the same repo-owned declaration extractor as assessment
inventory and the review queue. It records source and policy identities,
declared occurrences, lock bindings, coverage gaps and supplemental components.
The queue groups those same declaration IDs. Keep reports in `/tmp` or
ignored `.maintenance` storage so writing the report cannot change its
source inputs. An `inventory_recorded` result has
`release_discovery=not_requested` and `vulnerability_status=incomplete`.
See the [clean-checkout rehearsal](evidence/2026-12-26-renovate-independent-discovery.md).

## Historical Renovate comparison

Use a retained, sealed Renovate inventory from the same dependency inputs to
check historical coverage.

```bash
./scripts/dev/dependency_updates.sh shadow-renovate /path/to/retained-renovate-inventory.json
```

The comparison verifies the retained inventory and resolved config digests,
checks active dependency input hashes, and reports the previous Renovate tool
declaration as retired. Other missing declarations and changed active inputs
remain visible. The command uses the recorded extraction and rules. See the
[historical comparison and its limits](evidence/2026-12-25-renovate-shadow.md).

For source-bound settings, selected graphs and native checks, use the
[Kotlin rehearsal profiles](kotlin-rehearsal.md). The same entry point provides
[executor fixtures and recovery](executor-guide.md).

## Evidence evaluation

```bash
./scripts/dev/dependency_updates.sh evaluate \
  /tmp/mobi-inventory.json /tmp/mobi-evidence.json > /tmp/mobi-assessment.json
```

This command validates supplied evidence; this slice does not acquire release
catalogs or advisory databases. Use the exact inventory ID, component ID and
resolved input ID/digest from discovery. The minimal packet shape is:

```json
{
  "schema": 1,
  "inventory_id": "<inventory.id>",
  "releases": [{
    "component_id": "<components[n].id>",
    "provider": {
      "status": "ok",
      "complete": true,
      "url": "https://primary-provider.example/releases",
      "retrieved_at": "<UTC ISO-8601 timestamp>",
      "response_sha256": "<SHA-256 of preserved provider response>"
    },
    "versions": [{
      "version": "1.1.1",
      "published_at": "<verified UTC publication timestamp>",
      "prerelease": false
    }]
  }],
  "advisories": [{
    "input_id": "<resolved_inputs[n].id>",
    "input_sha256": "<resolved_inputs[n].sha256>",
    "provider": {
      "status": "ok",
      "complete": true,
      "url": "https://primary-provider.example/advisories",
      "retrieved_at": "<UTC ISO-8601 timestamp>",
      "response_sha256": "<SHA-256 of preserved provider response>"
    },
    "findings": [{"id": "<advisory ID>", "severity": "high"}]
  }]
}
```

Supply a receipt for every recorded resolved input. Preserve actual response
bytes and query details alongside the packet for review. A syntactically valid
URL/digest or `complete=true` assertion is **not authenticated provider evidence**:
the evaluator does not fetch or independently verify that response. It validates
the contract, timestamps and inventory bindings. Provider acquisition, response
verification and target graph completion remain later work.

`maintenance-policy.json` requires stable releases to be at least seven days old,
retains major updates for separate review, and enforces captured simple `<version`
ceilings. Every candidate and exclusion remains visible. Non-SemVer versions,
unknown publication dates, incomplete providers and unsupported ceilings are
incomplete; older/equal versions are not upgrade candidates. Provider metadata
expires after 24 hours. High/critical advisories block; unknown severity requires
triage, and lower findings remain in the report.

Ceilings in a retained inventory apply to its named evidence scope. New
release assessments use the repository's [assessment policy](release-assessment.md)
and applicable publisher compatibility evidence.

Exit codes: `0` is successful inventory/verification or `checks_passed` for the
**named** evaluation scope. An incomplete or blocked result exits with `2`.
Invalid input or failed identity validation exits with `1`. Empty release evidence and
missing advisory receipts cannot pass. `checks_passed` never authorizes adoption,
claims all dependencies have updates checked, or substitutes for release-note
assessment, native rehearsal, pre-commit review or release packaging.

## Recovery and cleanup

- Missing tools: use the normal pinned quality-tool setup.
- Source/config/policy drift: keep the user's edits and rerun discovery; never
  stash, restore or overwrite caller files to manufacture matching evidence.
- Provider failure or stale evidence: reacquire the exact missing evidence and
  reevaluate. Do not replace unavailable responses with empty success arrays.
The common Ruby core and policy have no Android/Xcode/Erlang/PostgreSQL dependency.
Kotlin supplementation is a separate adapter; Elixir reports `not_applicable`
until a `mix.exs` exists, then `incomplete` pending explicit activation. The dormant
profile lists format, compile warnings, Credo, Sobelow, Boundary, vulnerability
checks, ExUnit, isolated PostgreSQL and dependency rehearsal. See the
[Elixir profile](elixir-profile.md); discovery does not provision a backend.
