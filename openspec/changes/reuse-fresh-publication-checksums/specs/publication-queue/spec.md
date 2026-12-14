## ADDED Requirements

### Requirement: Reuse fresh exact publication checksum receipts

The publication queue SHALL be able to reuse a bounded set of fresh whole-file checksum receipts from one prior completed sealed local assessment. Reuse SHALL verify the original receipt, data digest, retrieval time and the exact selected URL and input identities. It SHALL preserve the source packet reference and original retrieval time without consuming current provider request reservations.

#### Scenario: A fresh retained checksum matches the selected bytes

- **WHEN** a whole-file checksum from the prior sealed local assessment is in policy and matches all selected inputs for the exact URL
- **THEN** the queue records the original receipt and verifies the selected inputs using the existing phase binding

#### Scenario: A retained checksum fails the evidence contract

- **WHEN** a receipt is missing, stale, future-dated, unbound, corrupt or inconsistent with a selected input
- **THEN** it grants no reuse credit and the queue follows existing bounded acquisition
