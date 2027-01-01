# App Store listing

Copy these values into App Store Connect. Review them first: you are responsible for what you submit.

## Product page

**Name** (30 max)

```
SignOrScan
```

**Subtitle** (30 max)

```
Sign PDF & Word documents
```

**Promotional text** (170 max)

```
Scan paper or open a PDF or Word file, tap the highlighted blanks, and share a signed PDF. No account, your documents are never uploaded, and your original is kept.
```

**Keywords** (100 max)

```
signature,scanner,docx,form,esign,initials,contract,paperwork,filler,lease,waiver,scan,autograph
```

**Description** (4000 max)

```
Sign the form in front of you without creating an account or uploading it anywhere.

SignOrScan turns paper into PDFs, opens PDF and Word documents, helps you find the blanks and fills them in a few taps.

OPEN
• Import PDFs, or Word documents (.docx and .doc)
• Word files are converted to PDF on your iPhone, with a preview to check first

SCAN
• Capture pages with the camera, with automatic or manual capture
• Adjust the corners and choose how each page looks
• Keep as many pages as you need in one PDF

FILL AND SIGN
• Likely signature, date, name and initial blanks are highlighted
• Draw your signature, or type it in one of three handwriting styles
• Place your signature, initials, date, printed name or any text
• Move and resize anything you place, and set its thickness and opacity
• Save an address or phone number to reuse with one tap

STAY IN CONTROL
• Your original is kept and signing saves a separate copy
• Share the signed copy or the original with any app
• Your signature and other details are remembered only if you ask
• No account or ads. Documents are processed on your iPhone and never uploaded
• Sharing anonymous usage counts is optional and off unless you agree

GOOD TO KNOW
SignOrScan adds a visible signature. It does not verify identity or create a certificate-based digital signature. Field detection is approximate, so check your document before sharing it. Converting from Word can change layout and leave content out. Signatures are saved as PDF annotations that a compatible PDF app may be able to edit. Password-protected files are not supported.
```

**Screenshots** (required): upload [screenshots-6.3/](screenshots-6.3/) (1206 × 2622) in number order to **iPhone with Dynamic Island (medium display)**. The same set at 6.9-inch size (1320 × 2868) is in [screenshots/](screenshots/) for the large display. The app is iPhone only, so leave the iPad, Apple Watch and iPhone Duo tabs empty.

**Creative assets** (optional, shown on iOS 27 and later): [header.png](header.png) for Header (3840 × 1646) and [search.png](search.png) for Search Results (3840 × 2560). Both follow Apple's [safe areas](https://developer.apple.com/help/app-store-connect/reference/app-information/creative-assets-specifications); check them with **Preview** before submitting.

## App information

| Field | Value |
| --- | --- |
| Bundle ID | `com.zipzop.signorscan` |
| SKU | `signorscan-ios` |
| Primary language | English (U.S.) |
| Primary category | Productivity |
| Secondary category | Business |
| Age rating | Answer "None" or "No" to the content questions |
| Copyright | 2026 Zip Zop |
| Privacy policy URL | https://zip-zop.github.io/signorscan-ios/privacy.html |
| Support URL | https://zip-zop.github.io/signorscan-ios/support.html |
| Marketing URL (optional) | https://zip-zop.github.io/signorscan-ios/ |

## App Privacy

Usage sharing is switched on by the TelemetryDeck values in `project.yml`, so answer that you **collect data**, then select:

| Data type | Purpose | Linked to identity | Used for tracking |
| --- | --- | --- | --- |
| Identifiers → Device ID | Analytics | No | No |
| Usage Data → Product Interaction | Analytics | No | No |
| Diagnostics → Other Diagnostic Data | Analytics | No | No |

The first two follow [TelemetryDeck's guidance](https://telemetrydeck.com/docs/articles/apple-app-privacy/). The third covers the reasons imports fail, which Apple's definition of diagnostics includes. `SignOrScan/PrivacyInfo.xcprivacy` declares the same three.

If you ever upload a build with those values empty, nothing is sent and the answer is **Data Not Collected**.

## Notes for App Review

```
No account or sign-in is needed.

On first launch the app may ask whether to share anonymous usage counts. Either answer leaves every feature available.

To try signing: tap Import and choose any PDF or Word document, or tap Scan and photograph a printed form. A Word document is converted on the device; tap "Use this PDF" after checking the preview. Tap a highlighted blank, or anywhere on the page, to add a signature, date, name, initials or text. Tap Done to save a signed copy.

The camera is used only to scan documents. All document processing happens on the device.

The app adds visible signatures. It does not claim to verify identity or create certificate-based digital signatures.
```

## Questions App Store Connect will ask

- **Export compliance:** the app implements no encryption of its own. It uses Apple's CryptoKit for SHA-256 hashing, iOS file protection, and HTTPS through Apple's URLSession for optional usage sharing. This is normally exempt, but read Apple's current questions and answer them yourself.
- **EU trader status:** required to distribute in the European Union. If you declare yourself a trader, Apple shows your contact details on the product page.
- **Price:** your choice. The description does not promise one.
- **Seller name:** an individual developer account shows your legal name. To show "Zip Zop", enroll as an organization, which needs a registered legal entity and a D-U-N-S number.

## Before you submit

1. Join the Apple Developer Program.
2. In GitHub, open Settings → Pages and set Source to **GitHub Actions**, then confirm both URLs load.
3. Set your team in `Config/Local.xcconfig` and test on your iPhone: import, scan with the camera, sign, share and reopen.
4. In Xcode, choose Any iOS Device, then Product → Archive → Distribute App → App Store Connect.
5. Test that build with TestFlight before submitting it for review. Each new upload needs a higher `CURRENT_PROJECT_VERSION` in `project.yml`; run `xcodegen generate` after changing it.
