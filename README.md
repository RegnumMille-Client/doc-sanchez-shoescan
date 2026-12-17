# Doc Sanchez ShoeScan — iPhone Prototype

Native **Swift + SwiftUI** iPhone app prototype that photographs **one shoe** from three angles — **Top**, **Bottom (Outsole)**, and **Back (Heel)** — checks each photo's quality on the device, and sends the normalized images to an analysis service that flags foot-strike / wear patterns (overpronation, supination, neutral, heel-strike wear).

In this prototype the analysis service is **mocked** so the full flow can be demonstrated end to end before Doc Sanchez's proprietary algorithm is connected. See [Connecting the real algorithm](#connecting-the-real-algorithm).

- **Requirements:** Xcode 16 or later (built and tested with Xcode 26.2), iOS 17.0 or later
- **Bundle ID:** `com.matthewsykes.docsanchez.shoescan` (display name "ShoeScan")
- **Signing:** Automatic, "Apple Development"

## What works end to end

- **Home / scan history** — scans are grouped by shoe (named shoe profiles), newest first, with thumbnails and the result for each scan. Shoes and their scans can be deleted.
- **3-step guided capture (AVFoundation)** for one shoe: Top → Bottom (Outsole) → Back (Heel).
  - Translucent alignment silhouette for each angle.
  - Left / Right shoe selection.
  - CoreMotion level indicator that shows when the phone is held at the right pose for the current angle.
- **On-device quality checks** — sharpness (Laplacian variance), lighting (luminance histogram), and subject framing (Vision saliency). Blurry or low-light photos are flagged.
- **Review / retake screen** for each angle, showing the quality checks before the photo is accepted.
- **Image normalization** — orientation is fixed, images are scaled to a maximum of 1600 px, and encoded as JPEG (quality 0.85) before analysis.
- **Results screen** — detected pattern, confidence, severity, wear zones, and guidance, plus a non-diagnostic wellness disclaimer: *"Informational footwear & gait guidance only — not a medical diagnosis."*
- **Retake-angle rejection** — if the analysis service reports that an angle can't be analyzed, the app asks the user to retake that specific angle and continues the scan.
- **Simulator / Debug bar** — the iOS Simulator has no camera, so the capture screen shows a debug bar with *Photo Library*, *Sample Shoe Photo* (good / blurry / dark), and a *Scenario* menu (Overpronation, Supination, Neutral, Heel-Strike Wear, and retake rejections for Back or Bottom). This lets the whole flow be exercised without a device.

## What's mocked

- **Analysis results** come from `MockShoeAnalysisService` (`DocSanchezShoeScan/Services/ShoeAnalysisService.swift`). It returns realistic results for overpronation, supination, neutral, and heel-strike wear, each with confidence and severity, plus a "retake this angle" rejection case. Nothing is sent over the network.
- **Sample shoe images** (`DocSanchezShoeScan/Resources/Samples/`) are generated illustrations used by the debug bar, not real photographs.
- **Level indicator in the Simulator** — the Simulator has no motion hardware, so the CoreMotion level indicator shows a simulated, gently settling reading. On a real iPhone it uses the device's motion sensors.
- **Cloud API client** — `CloudShoeAnalysisService` is a stub that documents the expected REST contract and is not wired up.

## Connecting the real algorithm

All analysis goes through the `ShoeAnalysisService` protocol. `AppEnvironment` (`DocSanchezShoeScan/App/DocSanchezShoeScanApp.swift`) is the single place where the implementation is chosen.

Change this line in `AppEnvironment.init()`:

```swift
analysisService = MockShoeAnalysisService(latency: demo.isDemo ? .milliseconds(300) : .milliseconds(900))
```

to:

```swift
if let baseURL = URL(string: "https://api.docsanchez.example") {
    analysisService = CloudShoeAnalysisService(baseURL: baseURL,
                                               tokenProvider: { /* return the API token */ nil })
}
```

Then implement the request/response mapping in `CloudShoeAnalysisService`, following the contract documented there. The expected contract below is a proposal to confirm with Doc Sanchez:

```
POST {baseURL}/v1/shoe-scans            multipart/form-data
  fields: scan_id, shoe_id, shoe_name, side ("left"|"right")
  files:  top, bottom, back             (normalized JPEG, max 1600px, q=0.85)
200 -> { "status": "completed", "pattern": "overpronation", "confidence": 0.87,
         "severity": "moderate", "wear_zones": [...], "recommendations": [...] }
422 -> { "status": "retake_required", "angle": "back", "reason": "..." }
```

If the algorithm is delivered as an on-device Core ML model instead of a cloud API, add a new `ShoeAnalysisService` conformer that runs the model and inject it the same way.

## Preview gallery

Simulator screenshots (iPhone):

| Home / history by shoe | Guided capture |
| --- | --- |
| ![Home and scan history grouped by shoe](screenshots/01-home-history.png) | ![Guided capture with alignment silhouette](screenshots/02-guided-capture.png) |

| Review & quality checks | Low-light warning |
| --- | --- |
| ![Review screen with quality checks](screenshots/03-review-quality.png) | ![Review screen flagging a dark photo](screenshots/03b-review-quality-dark-warning.png) |

| Results | Results — neutral |
| --- | --- |
| ![Results screen](screenshots/04-results.png) | ![Results screen for a neutral pattern](screenshots/04b-results-neutral.png) |

| Retake-angle rejection |
| --- |
| ![Retake this angle rejection](screenshots/05-retake-rejection.png) |

## Project layout

```
DocSanchezShoeScan.xcodeproj        Xcode project (shared scheme included)
DocSanchezShoeScan/
  App/                             App entry point and AppEnvironment (service selection)
  Models/                          Shoe, scan, result models and the wellness disclaimer
  Services/                        Camera (AVFoundation), motion level (CoreMotion), quality checks
                                   (Vision), image normalization, analysis service, history store,
                                   sample images
  Views/                           Home, capture flow, overlays, review, results
  Resources/Samples/               Sample shoe illustrations for the debug bar
  Assets.xcassets/                 App icon and accent color
DocSanchezShoeScanTests/           XCTest unit tests
screenshots/                       Simulator screenshots used in this README
```

## Build and run in the Simulator

1. Open `DocSanchezShoeScan.xcodeproj` in Xcode.
2. Choose an iPhone simulator (for example iPhone 16 Pro or iPhone 17 Pro).
3. Press **Run** (⌘R).
4. On the capture screen, use the **Simulator / Debug** bar to pick a photo from the library or use a sample shoe photo, and to choose a mock result scenario.

Or from the command line:

```bash
xcodebuild build -project DocSanchezShoeScan.xcodeproj -scheme DocSanchezShoeScan \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

### Screenshot / demo launch arguments (optional)

Edit Scheme → Run → Arguments and add:

- `--demo-screen home|capture|review|review-warn|results|retake`
- optionally `--demo-scenario overpronation|supination|neutral|heelStrikeWear|retakeBack|retakeBottom`

Demo launches use seeded demo history in a temporary folder and never touch real history.

## Install on a physical iPhone

A free Apple ID ("Personal Team") is enough to install the prototype for testing; a paid Apple Developer Program membership is not required.

1. Connect the iPhone to the Mac with a cable (or pair it wirelessly in Xcode → Window → Devices and Simulators). Unlock the phone and tap **Trust** if asked.
2. Open `DocSanchezShoeScan.xcodeproj` in Xcode and select the iPhone as the run destination.
3. Select the **DocSanchezShoeScan** target → **Signing & Capabilities**. Make sure **Automatically manage signing** is checked and pick your own Apple ID team under **Team**. (The project currently references the original developer's team; Xcode will ask you to choose yours if that team isn't on your Mac.) If Xcode reports that the bundle identifier is unavailable, change it to a unique value.
4. Press **Run** (⌘R). Xcode builds, signs, and installs the app.
5. **One-time trust step:** on the iPhone, open **Settings → General → VPN & Device Management**, tap the developer profile under *Developer App*, and tap **Trust**. Then open ShoeScan from the Home Screen.
6. Allow camera access when prompted so the guided capture flow can use the camera.

Notes: apps signed with a free Personal Team expire after 7 days and must be reinstalled from Xcode. Enable **Developer Mode** on the iPhone (Settings → Privacy & Security → Developer Mode) if iOS asks for it.

## Tests

In Xcode, press **⌘U**, or from the command line:

```bash
xcodebuild test -project DocSanchezShoeScan.xcodeproj -scheme DocSanchezShoeScan \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

The unit tests cover image normalization, the sharpness / lighting / framing checks, the mock analysis scenarios (including retake rejection), the cloud service stub contract, the capture session flow (including retakes that keep the other two angles), scan history grouping, deletion, and persistence, and the demo launch configuration.

## Disclaimer

ShoeScan provides informational footwear and gait guidance only and is not a medical device or a medical diagnosis.
