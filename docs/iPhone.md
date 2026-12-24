# AccessionScan on iPhone

The iPhone target uses the same offline page, model and catalogue as HarmonyOS. A native AVFoundation preview sits behind the Live card. The app asks for another crop only when the reader is ready. Photos use the system picker and CSV export uses the Files picker. The iPhone interface supports portrait orientation.

## Install a development build

1. On a Mac, open `ios/AccessionScan.xcodeproj` from an unpacked copy of the complete project. Keep the sibling `harmonyos` directory in place. The iPhone target reads the shared page from that directory at build time.
2. Use [Xcode with support for the iOS version on your iPhone](https://developer.apple.com/support/xcode/). Sign in to your Apple Account in Xcode settings. Under **AccessionScan → Signing & Capabilities**, select your team and automatic signing. Set a unique bundle identifier if Xcode asks for one. Keep that identifier for subsequent builds.
3. Connect and trust the iPhone. Enable Developer Mode if prompted. Choose the iPhone as the run destination and press **Run**. See [Apple’s guide to running on a device](https://developer.apple.com/documentation/xcode/running-your-app-on-simulated-or-physical-devices).
4. Open **Live scan** and allow camera access. If access is denied, you can still choose a local image, type a name or search the catalogue.

An unsigned IPA is a build artifact. A physical iPhone requires a signed and provisioned app. A free Personal Team has a short provisioning period. See [Apple’s membership comparison](https://developer.apple.com/support/compare-memberships/). Keep exports before deleting a build or changing the app identifier.

## Offline acceptance check

1. Select a photo stored on the phone or print **Cal-0** and **7061** on one line. Turn on Airplane Mode. Keep the whole line within the corners.
2. Check the spelling and ID. **Cal-0** and **Col-0** are different accessions. A single label should count once after two matching frames and stay marked **Check**. Two identifiers that agree can produce **Matched**.
3. Show **5811** with **CS78819**. Confirm that the app flags the disagreement. Keep a clipped or incomplete number in view to check that it needs review.
4. Try **Pause**, **Resume** and **Stop**. Use **Add to list → Select all**. Save the session CSV and list CSV to **On My iPhone**. Reopen the app and check that the history and list remain available.

## Development checks

The repository workflow compiles an unsigned device build and checks the bundled model on a simulator with a printed label. The simulator exercises the WebKit bridge, local storage and recognition without opening a camera. With a simulator runtime installed on a Mac, run `bash ios/check-simulator.sh` from the repository root. This script installs a debug build on a simulator. Physical autofocus, exposure, thermal performance and end-to-end recording time require a phone.

The local page receives a fixed `.invalid` base URL for a stable storage origin. The bytes come from the app bundle. The page policy blocks remote resources. Recognition uses a local worker, WebAssembly and the embedded catalogue. An iCloud photo may need downloading by the system picker first. For entirely offline testing, pick an image already available on the phone.
