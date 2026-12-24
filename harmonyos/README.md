# AccessionScan 1.5.4 · Faster Live recording

The public build includes 14 example accessions and printed practice labels. A private build can supply the full offline catalogue. Examples in this guide refer to 1.5.4.

## Check similar names

The narrow guide keeps the same width and height as version 1.5.1. The reader can add plain space at the sides of an image to help separate letters and numbers. It never reads beyond the visible frame. For a possible mixed name the app can also check the original frame. A second pass can add processing time.

An edge mark no longer prevents the app from trying to read the text. Tap **Review** to check the label before recording it if a mark touches the edge or two readings disagree. When the live card shows a similar name, check the exact spelling, number and stock code. Cal-0 (7061, CS76460) and Col-0 (6909, CS76778) are different accessions. Keep the hyphen and number in view. A name alone remains a suggestion. A second matching identifier is stronger evidence.

## Start a session

The home screen has **Live scan** and **History** above the classic camera, photo, and keyboard tools. The label on this screen is an example. It does not start the camera or create a log entry. The Live frame is 40% narrower than in version 1.4. Its height and center are unchanged. Fit a whole line inside the corners, leaving a little space around the ink.

- Check the counter at the upper left. The floating card is an early preview. Only a change in the counter indicates a new scan.
- A complete name, sample ID or stock code that matches exactly one entry can now reach the counter on the second consecutive matching frame. The scanner requests that repeat sooner. Single labels still appear as **Check**. Two agreeing identifiers can give a **Matched** result. Less certain readings still need at least three consistent readings over 420 ms or longer. Camera delivery and processing add time.
- If handwriting appears cut off at a border, move the whole label into the frame or tap the result to confirm it. An isolated one-to-three-digit number or a possible prefix stays out of the log until you tap the card and select a complete sample. For example, 994 is a real ID and could also be the beginning of 9945. Some handwriting can still be misread. Check the plate before using the result.
- Conflicting IDs require review. If one identifier may be the clipped version of another label on the same line, the app waits for confirmation. Select several entries only for separate samples.
- **Pause** freezes the label. **Resume** continues the current session. Returning home leaves it open. **Resume Live** continues from home. The counter opens the session log. **Stop** finishes the session.
- For several lines, use **Photo** or **Camera** on the home screen and read one area at a time. **Type IDs**, **Catalogue** and **Saved** are available offline. The bookmark and plus controls manage Saved separately from the live log.
- If a preview appears rotated, black or incorrectly aligned, open **…** in Live and switch to standard preview.

## Add Live samples to a saved list

1. During Live, tap the counter to pause and open the current session. You can also tap **Stop** or choose any past session in **History**.
2. Tap **Add to list**. Choose an existing destination or tap **New list** and enter its name.
3. Matched and confirmed samples are selected automatically. Use **Select all** to include every eligible sample, including exact single-label suggestions and rows beyond **Show more**. With a search active, **Select all results** changes only matching rows. Other selections stay as they were. **Clear** resets the entire selection. You can untick individual rows. Tapping **Add** confirms any selected suggestions for this list only. For an ambiguous label, conflicting IDs or a fuzzy suggestion, go back to the session and review the scan first. Excluded scans stay out.
4. Tap **Add** with the selected count. Existing entries and their germination and propagation notes are preserved. Each sample ID appears once per list. The destination becomes the active list. Changes to a saved list do not change the source session.
5. Tap **Export list CSV** to save the entire destination list, including samples from earlier sessions. Alternatively, open **Saved → Export CSV** or tap the list name and choose **CSV** beside any list. Searching a list changes only what you see. The export always contains the whole list.

A list CSV includes sample IDs, names, stock codes, stratification, vernalization, reported phenotype, germination and propagation notes. The session CSV below also includes unresolved readings, repeat counts and timing.

## Review, export and clear

From **Stop** or **History**, open a session. **To check** shows unresolved readings. Select any row to correct its identification, mark it for review or **Exclude from CSV**. Exclusion is reversible. A continuous label counts once. After you move on to another sample or clear the frame, a repeat can add a new scan to the history.

**Session CSV** exports the selected session, including rows outside the current filter and skipping excluded scans. Each known sample appears once even if you scanned several names, stock codes or IDs for it. The first sighting controls order. The representative label comes from the first manually confirmed scan if available, then from a corroborated match, then from an exact provisional reading. The added columns report how many scans contributed, which scan numbers they came from, and which still need review. One reading confirmed as several samples can contribute to several rows.

Unconfirmed suggestions stay in the Proposed columns. A guessed match is never promoted to a confirmed sample by repetition. Unresolved readings and conflicts are retained separately and grouped by normalized text and status. Reader ms measures an individual crop. It excludes the wait for repeat observations, camera delivery, and manual review.

**History → Clear history** removes completed sessions after confirmation. To include an open session, stop it first. This operation cannot be undone. Saved lists, existing exports and the independent diagnostic **Trials** log are preserved. To clear those diagnostic readings, use **Trials → Clear log**. No camera images are stored in either log. Export before removing the app or clearing its data.

## Native build

This HarmonyOS Stage project embeds the trained reader and catalogue in entry/src/main/resources/rawfile/index.html. It requires HarmonyOS 5.0.1 (API 13) or later. Only camera access while the app is in use is requested. It declares no network permission. Use DevEco Studio or Huawei Command Line Tools with the HarmonyOS SDK and your own authorized signing profile. The bundle is org.accessionscan.lab. The source archive contains no signing keys. Keep the signing identity for in-place updates. Debug packages are restricted to their registered devices.

The checks folder contains offline camera and bridge simulations for Node 24. The shared browser test is in [tests](../tests).
