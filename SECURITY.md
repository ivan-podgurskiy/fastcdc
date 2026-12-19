# Security

## Reporting

Report vulnerabilities privately through GitHub's "Report a vulnerability" on the repository.

## Notes for users

- Chunking and hashing run in native code inside the BEAM. The bridge validates its arguments and uses no
  `unsafe` code of its own, but a native crash would take down the VM. No crash-proof claim is made.
- The native layer has no filesystem or network access and keeps no state between calls.
- A seed changes boundaries. It is not a secret key and gives no confidentiality.
- Deduplicating across tenants can reveal that an object already exists. Scope stores by tenant unless you
  have decided that this is acceptable.
- A digest identifies content. It is not proof of ownership and does not replace authorization.
- Precompiled libraries are verified against checksums shipped in the Hex package. Do not bypass that check.
- Apply your own limits on input size and concurrency to untrusted callers.
