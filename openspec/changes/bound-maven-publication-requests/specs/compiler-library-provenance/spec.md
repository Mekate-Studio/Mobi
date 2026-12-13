## ADDED Requirements

### Requirement: Continue affordable publication checks within the shared byte budget

When the queue refuses a publication request at its own aggregate byte check,
it SHALL retain the publication as pending with its specific refusal and
continue to later publications within the existing queue and provider limits.

#### Scenario: An artifact cannot fit and a checksum can

- **WHEN** an archive reservation exceeds remaining aggregate headroom
- **THEN** the archive stays pending without a transport charge and a later
  checksum can be collected and checked against both phases

#### Scenario: A separate limit stops collection

- **WHEN** later collection reaches a request, deadline or provider pause
- **THEN** the queue retains that stop reason and the earlier byte refusals
