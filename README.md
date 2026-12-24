# AccessionScan 1.5.4

**Read handwritten *Arabidopsis thaliana* labels, check the accession and take a sample list back to the bench.** AccessionScan runs recognition and catalogue lookup on the phone. After installation, scanning and searching work without an internet connection.

Point the camera at a name such as **Cal-0**, a sample ID such as **7061**, or a stock code such as **CS76460**. The live card shows the proposed identity, alternative identifiers and vernalization information. The detail view can also show stratification, flowering, reported phenotype and the evidence recorded in the catalogue. Missing values remain unknown.

> **Public example edition.** This repository contains the 1.5.4 application and trained reader, with 14 example accessions, 10 stock identifiers and printed practice labels. The full lab edition uses 7,589 accessions and 1,883 searchable stock codes. Private inventory details, the source workbook, original plate images and device signing material are excluded. The example edition is for evaluating the scanner. It cannot identify accessions missing from its catalogue.

<p align="center">
  <img src="docs/home.png" width="30%" alt="Home screen with Live scan, History, Camera, Photo and Type IDs">
  <img src="docs/live.png" width="30%" alt="Cal-0 appears as ID 7061 with similar name Col-0 highlighted for review">
  <img src="docs/session.png" width="30%" alt="Completed session with Add to list and Session CSV">
</p>

<p align="center"><em>WebKit preview at iPhone 13 mini dimensions with a simulated camera view.</em></p>

## Scan a plate

1. Open **Live scan** and allow camera access. Keep one horizontal line inside the corners, with space around the writing.
2. Read the result card and watch the counter. A single complete, unique identifier can enter the session after two consecutive matching frames. It stays marked **Check**. Two different identifiers agreeing on one accession can produce **Matched**.
3. Tap a card to see alternatives or correct a reading. For a partial number, an edge crossing or two conflicting interpretations, review the full label. Use **Type** if the writing is unclear. Move to the next sample or clear the frame between visits.
4. **Pause** freezes the current view. **Resume** continues the same session. **Stop** opens the finished session for review.
5. Use **Add to list** to choose samples individually or **Select all**. With a filter active you can select all matching results, including those beyond the current page. Review conflicts before adding them.

**Camera** captures a still photo. **Photo** opens a local image and lets you select several lines separately. **Catalogue** supports offline searches. The sample lookup is specific to the bundled catalogue.

### Try these labels

| Input | What to look for |
| --- | --- |
| `Cal-0` and `Col-0` | Similar names, different IDs, 7061 and 6909 |
| `6413 CS78819` | Two identifiers agree on Ull3-4 |
| `5395 N79005 CS79005` | Three identifiers point to one accession |
| `CIBC-5` | Two possible accessions. Add `CS78894` to narrow the choice |
| `5811 CS78819` | The identifiers disagree. Choose the correct record or confirm separate samples |
| `994` | A real short ID that could be the start of 9945. Explicit review is required |

## Records and export

- **History** holds live sessions. You can correct a scan, exclude it from export or restore it. Clearing completed sessions leaves saved lists intact.
- **Session CSV** groups repeated readings of a known sample, retains scan numbers and repeat counts, and separates proposed matches from confirmed IDs. Check any unresolved rows before analysis.
- **Saved** holds named lists with unique sample IDs, germination status and notes. **Export list CSV** exports the selected list, including available catalogue fields.
- **Trials** records local timing and recognition text. Live camera frames are processed in memory. Export important records before deleting the app or clearing its data. Files saved to a cloud destination are subject to that provider's sync settings.

## Hardware and software

| Platform | Device requirements | Build and installation |
| --- | --- | --- |
| HarmonyOS | Native HarmonyOS phone, 5.0.1 (API 13) or later. Developed on a Pura X View | Open [harmonyos](harmonyos/) in DevEco Studio with the appropriate HarmonyOS SDK. Configure signing for your test device. See the [guide](harmonyos/README.md). |
| iPhone | An arm64 iPhone running iOS 17 or later. Portrait orientation. The compact layout targets the iPhone 13 mini | Open [ios/AccessionScan.xcodeproj](ios/AccessionScan.xcodeproj) with a compatible Xcode on macOS. Select a development team and sign for your iPhone. See the [iPhone guide](docs/iPhone.md). |

A rear camera with autofocus is recommended for Live. Allow camera access for Live and still capture. Manual lookup and local photo selection can be used without camera access. The app uses the phone's CPU and WebAssembly. No external GPU, OCR service or server is required. There is no measured minimum RAM specification. Download the complete repository so both targets can find their shared files.

## How it works

The app crops the visible guide, checks for blank and clipped frames, detects text regions and reads them with a locally adapted PP-OCRv5 recognizer running through ONNX Runtime Web. Catalogue matching checks names, IDs and stock numbers together. A prefix, uncertain stock link or conflict can change what the app asks you to review. Repeated recognition alone never confirms an ambiguous sample.

Version 1.5.4 requests the second clean frame sooner. In fixed-interval desktop tests of the full edition, five single labels reached the session counter after 180 ms instead of 540 ms at 180 ms intervals, and 300 ms instead of 600 ms at 300 ms intervals. These figures measure the recording rule after a match appears. They exclude camera and recognition time. The milliseconds on a live card measure one crop. Phone speed and accuracy depend on lighting, focus, handwriting and device load.

## Source and checks

Both targets package [one self-contained page](harmonyos/entry/src/main/resources/rawfile/index.html). The iPhone target reads it at build time. It has no HarmonyOS runtime dependency. The native projects handle camera access, the system photo picker and CSV saving. The shared page contains the interface, catalogue, model, resolver and session logic.

With Node.js 24, run the following from the repository root.

```sh
node tools/page.mjs check
node harmonyos/checks/bridge.mjs
node harmonyos/checks/live.mjs
```

To edit the page, run `node tools/page.mjs unpack` once. Edit the files in `scratch/page/` and run `node tools/page.mjs pack` to rebuild the shared page. Packing checks the 1.5.4 model fingerprint and reference lookups. The compiled page contains the catalogue in plain text. Keep private data in a separate local copy and review the output before committing.

For the desktop WebKit smoke test, install Playwright and its WebKit browser, then run `node tests/ios-webkit.cjs`. Windows WebKit uses a test-only image resize adapter. The [iOS workflow](.github/workflows/ios.yml) builds an unsigned IPA and checks a printed label in the iOS Simulator. An unsigned IPA requires Apple signing before installation. Test focus, camera alignment and speed on a physical phone.

The [third-party notices](THIRD_PARTY_NOTICES.txt) identify the adapted model, dictionary, runtime and their licences.
