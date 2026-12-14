## Decisions

Keep one pointer to a completed local assessment under ignored storage. The assessment verifies the packet seal and policy identity before reading raw bodies. Only exact selected Maven checksum URLs and independently matching selected identities are eligible. Original retrieval time, transport fingerprint and body digest remain authoritative for freshness.

Materialize reused evidence in the current packet before network batching, record the source and verify the binding again on resume. The original source packet remains untouched. Reuse does not apply to archive members or advisory data.
