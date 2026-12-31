# Security and assurance
Threat model: sensitive documents and reusable signatures on a personal device. No document upload. The only analytics are opt-in anonymous counts sent to TelemetryDeck: every value comes from the fixed categories in `UsageEvent`, never from document contents, file names or typed text. Adding a free-form string to an event needs a privacy review. Original PDFs are immutable by convention and protected at rest using iOS file protection. Review metadata protection and backup policy before release; offline does not automatically exclude iCloud device backups.

A SHA-256 digest detects byte changes only relative to a trusted reference. Local audit records and device timestamps are mutable; do not advertise nonrepudiation, certified identity, or trusted timestamps. Future authenticated manifests may use Secure Enclave keys, with explicit key lifecycle and verification design. Face ID is device-user authentication, not legal identity verification.

Validate untrusted PDF inputs, impose resource limits, avoid logging document contents, clean temporary exports and provide deletion controls. Do not silently reuse signatures. Obtain explicit intent for each finalized document. Legal compliance requires separate review.

Word files are untrusted input rendered by WebKit. Keep page JavaScript disabled, the data store non-persistent, and all remote requests blocked. Size, page-count, and load-time limits apply to Word files; PDF imports still have none.
