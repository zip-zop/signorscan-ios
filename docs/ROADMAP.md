# SignOrScan roadmap

**Reviewed:** 2026-12-23
**Scope:** iPhone-first, local PDF self-signing and scanning. This is a priority order, not a delivery-date commitment.

## Product direction

SignOrScan should make two jobs clear: scan or open a PDF, then fill and sign it and share the signed copy. Keep the core flow offline, account-free, and honest about what the signature proves. Keep multi-page scanning free (no page gating). Do not expand into a general PDF suite or remote-signing service without new evidence and explicit product approval.

The editor uses a tool row (Signature, Initials, Date, Name, Text) above the PDF, with highlighted blanks. The library keeps separate Import and Scan entry points. These are chosen design directions, not yet usability findings.

The competitive opening is a **hypothesis**, not a proven advantage over Apple Preview: SignOrScan may be easier to understand for people who want a focused scan-and-sign flow and a clearly preserved original. On-device processing alone is not a unique differentiator. Validate the task against Preview, which is bundled on current iOS, as well as a small set of relevant PDF and self-sign apps.

## Current state

Implemented in the app (simulator-verified):

- Local PDF library with import, rename, delete, and automatic opening into the editor.
- Field detection and highlighting for signature, initials, date, name, and free-text blanks.
- Auto-sized placement with move, resize, and delete handles; multiple values per document; typed text or three handwriting fonts; drawn or typed signatures; thickness and opacity.
- One signed copy beside the untouched original, with Signed/Original viewing and sharing.
- Opt-in saved signature, initials, name, and reusable text, viewable and clearable.
- Custom camera scanner (outline, countdown auto-capture, manual shutter, crop, rotate, filters, unlimited pages), with Apple's scanner as a fallback.
- Word (.docx, .doc) import, converted to PDF on the device with a preview and remote content blocked.
- Export as editable visual annotations, not a certificate-based digital signature or identity proof.

Still unverified or incomplete:

- Word conversion on a physical iPhone and with real-world documents. Text boxes, shapes, footers, multiple columns, and custom fonts have not been tested.
- The custom scanner and complete scan-to-share journey on physical hardware: capture timing, detection quality, lighting, flash, orientation, and file protection.
- Resource bounds for unusually large or hostile PDFs, startup reconciliation of file/database orphans, and recovery of temporary files after an interrupted process.
- A release audit of file protection, backups, privacy-manifest requirements, and logs. A privacy manifest is in place but has not been checked against an uploaded archive.
- Field-detection accuracy on real-world forms beyond the fictional samples.
- Usability and accessibility of the complete flow with people unfamiliar with SignOrScan.

## Priorities

### 1. Make the current flow dependable

Before adding more features:

- Test import → sign → share and scan → sign → share on physical devices, including cancellation and failure messages. Tune auto-capture timing and detection from that testing.
- Set and enforce defensible PDF import limits for file size, page count, and page/render dimensions. Handle encrypted, malformed, provider-backed, and cancelled imports without blocking the UI or exhausting memory.
- Add a reconciliation strategy for missing records/files and stale temporary artifacts. Report cleanup failures rather than hiding them.
- Audit file protection, device-backup behavior, required-reason APIs/privacy manifests, and diagnostics before external distribution.
- Walk the UI with VoiceOver and larger text; fix any issues that obstruct scanning, opening, filling, or sharing.

**Exit check:** supported-device end-to-end flows work, failure paths are explicit, originals are preserved, and induced storage failures leave a recoverable state. Do not set a numerical success-rate target until a representative test corpus and baseline exist.

### 2. Validate the product and chosen interaction

The ten-app market review is a strategically selected comparison set, not a verified top-ten ranking. The interface review examined vendor-selected App Store screenshots, not installed apps or complete live workflows. They cannot establish actual tap counts, speed, accessibility, or user preference.

Next, run small, consented task studies using fictional documents. Compare the same job in SignOrScan and Apple Preview; include Acrobat, PDF Expert, iScanner, or Signeasy where available. Observe whether people can scan or import, fill the right blanks, place values accurately, understand the highlights, and share the right copy. Record confusion and errors as well as completion. Treat a small study as directional, not representative market proof.

Use what people struggle with to rank the next features, and do not claim SignOrScan is faster until tested.

### 3. Next candidates, in the order evidence supports

- An "Open in SignOrScan" incoming share path if observed import friction justifies it.
- Checkboxes and imported signatures.
- Search and page reordering.

Keep field placement user-controlled, and never claim that detection finds every required blank.

### 4. Defer monetization and broader export choices until value is demonstrated

- Keep the basic scan, fill, sign, and share tasks free while evaluating the product. StoreKit, a one-time price, and subscription pricing are not decisions yet; the prior proposed price ranges and conversion targets were hypotheses, not research findings.
- Consider flattened export only if users or compatibility testing show that editable annotations are a real problem. Explain that flattening changes editability but does not make a signature identity-verified or certificate-based.
- Persist signing events only if a validated user need warrants retaining that sensitive metadata. Local hashes and timestamps are not trusted evidence or proof of identity.

## Explicitly out of scope for now

Accounts, cloud document storage/sync, remote signer routing, enterprise audit claims, AI document analysis, broad PDF conversion/editing (Word import is the one approved conversion), and identity or legal-validity guarantees. Any network service, analytics, or third-party runtime dependency requires separate approval and a privacy review; the one approved so far is opt-in anonymous usage counts to TelemetryDeck, without an SDK.

## Evidence and assumptions

- Repository, implementation status, and current risks: [assessment README](../research/plainsign-assessment-2026-12-19/README.md) and [repository assessment](../research/plainsign-assessment-2026-12-19/01-repository-assessment.md).
- Competitor positioning and selection limits: [market landscape](../research/plainsign-assessment-2026-12-19/02-market-landscape.md) and [research method and sources](../research/plainsign-assessment-2026-12-19/04-method-and-sources.md).
- App Store screenshots are promotional, vendor-selected static evidence; they do not prove current runtime behavior. The competitor set is not a download, revenue, or usage ranking.
- No pricing, retention, time-to-task, preference, or comparative-performance claim is validated by the research to date.
