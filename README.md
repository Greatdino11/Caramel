# Caramel

Called Latent until December 2026. The project, the bundle ID and the backup file type keep the old name, so rolls and backups carry on working.

An original iOS film camera inspired by how **mood.camera** (Alex Fox) works: a point-and-shoot with no live
filter preview, where each frame "develops" after you take it. All names, film looks, code and artwork here are new.

## How this was derived

mood.camera isn't installed on this Mac. App Store binaries are FairPlay-encrypted, and decrypting them would
mean circumventing DRM, so the app's code was **not** decompiled. The feature set comes from its public App Store
listing and a published review:

| Observed in public sources | How Caramel does it |
|---|---|
| No live preview of the look; result revealed after capture | Plain viewfinder; roll thumbnail "develops" in over ~2.4 s |
| 14 colour emulations, hide & reorder | Five films (4 colour, 1 B&W), always all in sight; the ones offered before still develop the photos taken on them |
| Phone photos look over-processed | Shoots **Apple ProRAW** and decodes it neutrally (no local tone mapping, sharpening or boost curve); the stock's film curve does the tone |
| Film grain modelled on development, adjustable | Midtone-weighted grain in gamma space, size per stock, a slider in the options and in Edit |
| Halation from the brightest highlights (gain map) | Highlight mask → wide + tight blur → tinted glow; iOS 18 loads the HDR gain map |
| Filmic, compressed dynamic range | `CIToneMapHeadroom` rolloff (iOS 18) + per-stock S-curve, black lift, white shoulder |
| On-screen exposure dial | ±2 EV ruler in ⅓ stops, drives the sensor's exposure bias on whichever camera is in use, and the print keeps the change |
| Multiple aspect ratios, optional grid & level | 3:2, 4:3, 1:1, 16:9, 65:24 pano; grid; CoreMotion level |
| Default lens per focal length | Lens buttons from the virtual device's switch-over zooms (.5 / 1 / tele) |
| (Requested) change the look afterwards | Every frame keeps a 10-bit "negative" (`<base>.neg.heic`) + recipe; re-develop on any stock from the roll |
| Lens character | Bloom, softness, lateral chromatic aberration, lens-flare ghosts from bright point sources |
| Custom frames added at capture | White, black or 35mm border, put round a copy when you share it |
| Optionally save the original too | Settings ▸ Photos ▸ Keep the original underneath |

Not built: a custom preset editor, 24MP mode. Double exposure, panorama and a date stamp are extras.

## Using it

- **Shoot:** shutter, or either volume button. Double-tap the viewfinder (or the camera button in its corner) for the front camera.
- **Options:** the button at the bottom right of the viewfinder: grain, flare, shape, timer, flash, panorama.
  Photo size (12MP, 48MP, Zero), macro and the grid are set once, in Settings ▸ Camera (at the bottom of the options).
- **Roll:** tap the thumbnail → newest frame full screen; swipe sideways, pinch/double-tap to zoom, swipe down for the grid.
  Long-press in the grid (or the ✓ button) to select several frames: save, share, re-develop, delete.
  Deleted frames keep their negatives in Settings ▸ Deleted photos until you put them back or clear them.
- **A photo** opens to look at: Share, Edit and Delete are under it, and the i has how it was taken. Share puts a border round a copy
  (white, black, 35mm) or lays it out for Instagram; the photo itself doesn't change.
- **Changed your mind:** Undo, in Edit, takes back the latest change, again for the one before (until the app closes).
  Original puts back the first print, any time later. The original print is kept once a frame is changed;
  Settings ▸ Storage & backup shows how much room they take and can discard them.
- **Edit** (from the photo's negative): Film = film + strength, Light = push/pull ±2 EV, Crop = full frame or any shape,
  Effects = grain, flare, halation, dust, light leak, date stamp.
- **Photos:** each frame is one asset, edited in place when re-developed; with "Keep the original underneath" the RAW
  is the base image and Photos ▸ Revert returns it.
- **Control Center / Lock Screen:** add the "Caramel Camera" control (iOS 18) — `LatentControls/` widget extension.
- **Portrait:** iPhone Portrait-mode photos you import keep their depth; Edit's Lens tool sets the lens (Classic, Bubble,
  Swirl), blur and focus.
- **Films:** there are five, all in a row on the camera: Gold (Kodak Gold), Memory (Fujifilm), Pine, Clear and Press (black & white).
  Tap Compare above them, or swipe up on them, to see your latest photo on each. A photo taken on a film that has since been removed keeps it, and can go back to it.
- Settings also has: location tagging, full-screen reveal, haptics, camera sounds, storage usage and discarding old negatives.

## Development

- **Tests:** `xcodebuild test -project Latent.xcodeproj -scheme Latent -destination 'platform=iOS Simulator,name=iPhone 16 Pro'`
  (film curves, crop maths, old-recipe compatibility, negative round-trip, roll archive safety, EXIF dates).
- **Lookbook:** `tools/lookbook.sh out.jpg [--raw]` renders sample photos (or `tools/lookbook-input/`) through
  every stock in the Simulator and writes a contact sheet — run before and after a look change.
- **Calibrating on real captures:** open a photo, i ▸ Share the negative (or select several ▸ Share negatives), AirDrop
  them here, put them in the app's `Documents/DemoNegatives/`, launch with `-demoNegatives`.
- **Installing without a cable:** `./install-when-ready.sh` waits for the phone (e.g. on its Personal Hotspot) and
  installs offline. `dist/Latent.ipa` is the same build for SideStore.
- **Backing up or moving the roll** (e.g. to a SideStore install): Settings ▸ Storage & backup ▸ Back up the roll / Bring a roll in (`.latentroll`).
  It needs as much free space as the roll takes, carries day names, links to Photos and any films made in earlier versions, and leaves Deleted frames out.
- **Expiry:** copies signed with a free Apple account stop opening after 7 days. Settings shows when; the app warns
  two days ahead, and can send a reminder. Install over the top: deleting the app deletes the roll.

## Layout

```
Latent/
  App/        LatentApp (theme), AppModel (capture → develop → save)
  Camera/     CameraController (AVFoundation), CameraPreview, LevelMonitor, SimulatedScene
  Film/       FilmStock (looks), LUT (cube generator), Darkroom (develop actor, LUT cache, lab exposure, NegativeCodec),
              FilmPipeline (Core Image stages), Finisher (date stamp, border, JPEG), DevelopTypes
  Storage/    RollStore (roll, negatives, recipes, Photos linking, storage), ShotStore (shots kept on disk until developed),
              PhotosQueue (frames that still have to reach Photos), RollArchive, Preferences
  LatentTests/  unit tests      tools/  lookbook contact sheets
  Shared/     OpenLatentIntent (used by the app and the control extension)
  LatentControls/  iOS 18 Control Center / Lock Screen control
  UI/         CameraScreen, Viewfinder, FilmStrip, ExposureDial, ControlDeck (roll, shutter, lenses), RollView, PhotoPager, FilmPicker, SettingsView
```

Pipeline (`Film/Darkroom.swift`), all from scene-linear light: crop → exposure → highlight mask → 64³ LUT
(colour in linear, then per-channel log-exposure S-curves = the film's characteristic curve, lifted/tinted black,
cream white; covers +5.5 stops) → halation → bloom → softness → chromatic aberration → flare → vignette → grain
→ (date stamp / frame) → JPEG with original EXIF. Debug builds accept `-demoInput` to develop every image in the
app's Documents/DemoInput on every stock.

## Run

Open `Latent.xcodeproj` in Xcode, pick your team under Signing, the bundle ID is `dev.latentcam.app11da0f` (change if you like), and run
on an iPhone (iOS 17+). On the Simulator there is no camera, so the viewfinder shows a generated test scene and the
shutter develops it. To develop that scene on every stock at launch (Debug builds only), pass the launch argument `-demoRoll`.

Command line, without changing `xcode-select`:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcodebuild -project Latent.xcodeproj -scheme Latent -destination 'platform=iOS Simulator,name=iPhone 16 Pro' -derivedDataPath build/DerivedData build
```
