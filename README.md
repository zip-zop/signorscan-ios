# SignOrScan
Native iOS 18+ offline document signing and scanning utility. Swift 6, SwiftUI, SwiftData, PDFKit, Vision, AVFoundation, VisionKit, PencilKit, WebKit. No third-party runtime dependencies.

## Setup
On macOS with Xcode 26 or newer (the app still runs on iOS 18):

```sh
brew install xcodegen
xcodegen generate
open SignOrScan.xcodeproj
```
Select an iPhone simulator, or a physical device to use the camera scanner. In the simulator, the scanner offers an "Add sample page" button so review and crop can still be tried. Set your own signing team for device builds.

The app follows the device's appearance by default. Use **Menu → Appearance** to choose system, light, or dark mode; your choice is remembered. The menu also contains saved details, privacy and data information, an FAQ, and app information.

The app ID is `com.zipzop.signorscan`, and version 1 targets iPhone only. Earlier development builds used `com.example.inkstone` and `com.example.plainsign`; iOS treats each ID as a separate app, so documents in those builds are not migrated.

Signing settings belong in the git-ignored `Config/Local.xcconfig` (for example `DEVELOPMENT_TEAM = ABCDE12345`) so they survive `xcodegen generate`.

The app icon, library mark, and interface use the Paper Finch branding direction. To regenerate both icon assets from the same artwork:

```sh
swift docs/branding/generate-signorscan-icon.swift SignOrScan/Assets.xcassets/AppIcon.appiconset/AppIcon.png
cp SignOrScan/Assets.xcassets/AppIcon.appiconset/AppIcon.png SignOrScan/Assets.xcassets/BrandMark.imageset/BrandMark.png
```

The wordmark uses Alegreya Sans Bold, bundled for offline use. Copyright 2013 The Alegreya Sans Project Authors; distributed under the [SIL Open Font License 1.1](SignOrScan/Resources/Fonts/OFL.txt).

## App Store and website
[docs/store/listing.md](docs/store/listing.md) holds the listing text, App Privacy answer, review notes, screenshots, and submission steps.

`site/` is the plain HTML website with the privacy policy and support pages the app links to. `.github/workflows/pages.yml` publishes it to GitHub Pages once **Settings → Pages → Source** is set to **GitHub Actions**. Update the policy and the in-app privacy text together. To preview locally:

```sh
python3 -m http.server --directory site
```

## Status
**Word import.** `.docx` and `.doc` files (up to 20 MB and 200 pages) are converted to PDF on the device with WebKit, with remote content blocked. A preview must be accepted before anything is saved, and only the converted PDF is kept. Layout is approximate and content can be left out. For `.docx`, the app rewrites the file first so underlined tabs and paragraph borders become signature lines, "page break before" and paper size are kept, symbol checkboxes keep their state, and footnotes are listed at the end. Known gaps: headers and footers appear once, columns become one, emoji show as empty boxes, and old `.doc` files get none of these fixes.

**Fill and sign.** Imported and scanned PDFs open straight into the signing view. SignOrScan highlights possible blanks and labels them as signature, initials, date, printed name, or free text. Tapping a highlighted blank fills it at a size that fits; tapping elsewhere offers the same choices anywhere on the page. A selected value has handles to move, resize, or delete it. A signature or initials can be drawn, or typed in one of three handwriting fonts (Casual, Neat, Script). Dates, names, and text can be typed or use the same fonts. **Style** sets thickness and opacity. The last choices are remembered. Only clearly signer-related labels are auto-filled (for example, "Date of birth" is free text, not today's date). Highlights stay on filled and empty blanks in the editor and the signed view until turned off under **Highlights**, and are never saved or shared.

**Signed copies.** **Done** saves one signed version beside the untouched original; editing replaces that signed version. The document view switches between Signed and Original and shares whichever is shown. Signatures and text are editable PDF annotations, not a certificate-based digital signature or proof of identity. PDFs that prohibit annotations cannot be signed. Documents can be renamed or deleted (which removes the original and signed copy).

**Saved details.** A signature, initials, name, or other text is remembered only if "Remember on this device" is switched on, or it is added under **Menu → Saved details**. Saved text is offered for one-tap reuse when adding text. Saved details shows what is saved and clears it item by item or all at once. The saved profile uses iOS file protection and is excluded from backups. Signed documents and their editing values are kept with the documents and may be included in device backups.

**Scanning.** A built-in camera scanner outlines the page, counts down, and captures automatically (or use the manual shutter), then waits for a new page before capturing again. Pages can be cropped, rotated, filtered, deleted, and added without a page limit. Apple's document scanner is available from the scanner's menu. Pages are saved into a new PDF; images are capped at 3,000 pixels on the longest side and JPEG compressed, so it is not a lossless capture. Temporary capture files are protected and normally removed after saving, cancellation, or error. An interrupted app termination can leave temporary files; automatic recovery remains planned.

Field detection uses PDF form fields, ruled and dotted lines, table cells, and nearby English labels, with on-device text recognition for image-only pages. Scans that are upside down or tilted by up to 10 degrees are straightened for detection only; scanned pages take a few seconds each. It is approximate: blanks can be missed or mislabeled, and you can always add something anywhere.

Simulator tests cover signing, field detection, export integrity, storage, cancellation, scan processing, settings navigation, and usage sharing. **The camera scanner has not been tested on a physical device.** File protection on device also still needs checking. There is no account.

## Usage sharing
Opt-in, anonymous counts go to [TelemetryDeck](https://telemetrydeck.com) over its [ingest API](https://telemetrydeck.com/docs/ingest/v3/), with no SDK. It is the only network request the app makes on its own. Documents, file names, labels and typed values are never included; `UsageEvent` in `SignOrScan/Services/Analytics.swift` lists everything that can be sent. Events are not queued, so ones recorded offline are lost.

It is **off until configured**. Create a TelemetryDeck account and app, then fill in both values in `project.yml` and run `xcodegen generate`:

```yaml
TELEMETRY_APP_ID: "your-app-id"
TELEMETRY_NAMESPACE: "your.namespace"
```

The app then asks on first launch, and **Menu** has a switch. Debug and simulator builds are flagged as test data (turn on Test Mode in the dashboard to see them); TestFlight builds count as real use. It has not been tried against the real service yet.

See docs/ROADMAP.md and docs/SECURITY.md. XcodeGen is a development-only dependency. The generated Xcode project is intentionally not committed.
