## Purpose

Acquire official assessment evidence using each provider's supported response format while preserving credential boundaries and bounded failure behavior.

## ADDED Requirements

### Requirement: Provider-specific content negotiation

The transport SHALL request GitHub's documented JSON media type only from its API, standard JSON from YouTrack and OSV, and unrestricted media for raw artifact/document hosts. Request and failure receipts MUST retain the selected media type.

#### Scenario: Official JSON and artifact responses

- **WHEN** an allowed official request is acquired
- **THEN** its response media type is selected for that provider
- **AND** existing parsing, raw-body hashing, cache and byte/deadline limits remain in force

### Requirement: Credential and failure boundaries

GitHub credentials MUST be sent only to the exact GitHub API host through the existing protected header channel. Protocol errors MUST remain explicit incomplete evidence within the same request budget, without credential forwarding, alternate media retries or endpoint fallback.

#### Scenario: Non-GitHub failure

- **WHEN** a YouTrack request fails or denies access
- **THEN** the failure is recorded once under the original identity and requested media type
- **AND** no GitHub credential or automatic fallback is sent
