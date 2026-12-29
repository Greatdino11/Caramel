# Caramel

*Called Latent until December 2026. The project, bundle ID and backup files keep the old name, so existing rolls carry on working.*

An iPhone camera that works like a film camera. You choose a film, take the photo without seeing the effect, and watch it develop. Caramel keeps a digital "negative" of every frame, so you can print it again on a different film later.

![One photo of pine trees, a red crane and a campus building, cut into seven strips that are each printed on a different film: Press, Twilight, Gold 200, Slide, Memory, Umber and Cross.](docs/films.jpg)

<sub>One photo I took with the app, printed on seven of the films it has had.</sub>

Caramel has five films: Gold 200, Memory, Pine, Clear and Press (black and white). Pine, Clear and Press are looks tuned by eye, and Memory is fitted to color data Fujifilm publishes. One goes much further: **Gold 200 is a simulation of the Kodak film** (called Physical Gold in the code), built from the film's own datasheet.

![Three screens: the camera with five film boxes under the viewfinder, a photo being edited with a row of films to print it on, and the same photo in the crop tool with a wheel to straighten it.](docs/app.png)

<sub>In the simulator, which has a drawn scene in place of a camera.</sub>

## Simulating a real film

A filter changes the colors of a finished photo. Gold 200 starts from the light in the scene and follows it through the film, the developer and the lab scanner:

```mermaid
flowchart LR
    A["Light from<br/>the RAW photo"] --> B["Lens<br/>flare, blur"]
    B --> C["Film<br/>three color layers,<br/>halation"]
    C --> D["Development<br/>layers affect each other,<br/>edges, grain"]
    D --> E["Lab scanner<br/>color correction,<br/>auto level, sharpening"]
    E --> F["Finished scan"]
```

- **The film's response comes from Kodak.** I digitized the curves in the Gold 200 datasheet (E-7022): how strongly each layer reacts to each wavelength, and how dense it gets with more light.
- **The heavy math runs ahead of time.** A Python model ([`tools/film`](tools/film)) works with full light spectra and bakes the result into lookup tables. The app runs those on the phone's GPU, along with the steps that depend on neighboring pixels, such as grain, halation and edge effects ([`PhysicalFilm.swift`](Latent/Film/PhysicalFilm.swift)).
- **It was tuned against real film**: matched film and digital shots of the same scenes, and several hundred lab scans.

![The same photo twice: on Gold, a softer look tuned by eye, and on Physical Gold, which has brighter highlights, stronger color and visible grain.](docs/gold.jpg)

<sub>Left: an older film, also called Gold, that was tuned by eye and has since been removed. Right: the simulation.</sub>

### Can you tell it from real film?

Sometimes. I trained a small classifier to pick the app's photos out from real Gold 200 scans, using scans I had kept aside and never tuned the film on. 50% would mean it can't tell. Real photographers get picked out too, because everyone has their own places and habits, so the fair target is their score.

| How often it's picked out | Caramel | Real photographers' film |
|---|---|---|
| **Daylight**, overall | 86% | 66–95% |
| Daylight, grain only | 54% | 49–73% |
| Daylight, color only | 88% | 72–78% |
| **Indoor lamps**, overall | 97% | 84–86% |

In daylight the grain and the overall look fall within the range of real film. The color doesn't yet, and lamp-lit rooms are still easy to spot. This is a small test, with four photographers in daylight and two under lamps (22 December 2026).

## The films

There were 27 until December 2026. Five was easier to choose from, so the rest were removed; photos already taken on them keep their look. The same photo on all 27:

![A grid of one photo of trees and a campus building, printed on all 27 films, from warm Honey to black and white Press, with Gold 200 highlighted.](docs/stocks.jpg)

## What else it does

- **Capture:** ProRAW, 48 MP, single-frame Bayer RAW, double exposures and stitched panoramas
- **Try another film:** tap a film's name under a photo to see the photo on it
- **Crop:** pinch to get closer, straighten, turn, or pick another shape
- **Develop again any time:** change the film, exposure, crop, grain, light leaks or date stamp from the saved negative, and undo it or go back to the first print
- **Portraits:** Portrait photos you import keep their depth, so lens blur and focus can change later
- **Around the phone:** Apple Watch shutter, Home Screen photo widget and Control Center button
- **Sharing:** a border or an Instagram layout goes on a copy, not on the photo
- **Backup:** the whole roll, negatives included, in one file
- **Photos library:** each frame stays one photo, updated in place when you develop it again

## Run it

You need Xcode and iOS 17 or later.

1. Open `Latent.xcodeproj`.
2. Under Signing, choose your team and change the bundle ID.
3. Run it on an iPhone.

The simulator has no camera, so the viewfinder shows a drawn test scene, the one in the screenshots. Launch with `-demoRoll` to develop it on every film.

> **Known issue:** in the iOS 18.2 simulator, developing a saved frame again gives a black picture. That simulator can't read back a full-size 10-bit HEIF it has just saved, even outside the app. The negatives themselves are fine and open normally on a Mac. One test fails there for the same reason.

<details>
<summary><b>How the code is organized</b></summary>

About 29,000 lines of Swift, plus 1,500 lines of Python for the film model.

| Path | What's there |
|---|---|
| `Latent/Camera/` | Capture with AVFoundation, exposure, level, location |
| `Latent/Film/` | The film engine: stocks, lookup tables, developing, Physical Gold, portraits, panoramas |
| `Latent/Storage/` | The roll, negatives and recipes, and syncing with Photos |
| `Latent/UI/` | Camera, roll, editing and settings, in SwiftUI |
| `LatentWatch/`, `LatentControls/` | Apple Watch app, widget and Control Center button |
| `LatentTests/` | More than 370 tests |
| `tools/film/` | The Python model of Kodak Gold 200 |
| `tools/lookbook.sh` | Renders sample photos on every film, to compare looks before and after a change |

The other films share one pipeline ([`Darkroom.swift`](Latent/Film/Darkroom.swift)), working on scene light: crop → exposure → color table and film curve → halation → bloom → softness → lens fringing → flare → vignette → grain → date stamp and border.

Run the tests:

```bash
xcodebuild test -project Latent.xcodeproj -scheme Latent -destination 'platform=iOS Simulator,name=iPhone 16 Pro'
```

`install-when-ready.sh` installs a build over Wi-Fi. Put your phone's device ID in a file named `.device` first (`xcrun devicectl list devices` shows it).

</details>

## Credits

- [mood.camera](https://mood.camera) by Alex Fox inspired the idea of a camera with no live preview. Caramel's code, film looks and artwork are its own.
- Film data: Kodak Alaris datasheet E-7022. The matched film and digital scenes are from [gold200-dataset](https://github.com/DhaliwalX/gold200-dataset) by DhaliwalX (CC BY-SA 4.0). The grain texture is made from [Gold 200 scans](https://www.optik-oldschool.com/blogs/blog/kodak-gold-200-35mm-vs-120) shared by Optik Oldschool. Memory is fitted to Fujifilm's published F-Log2 LUTs.
- I built Caramel with Claude (Anthropic) as a coding partner. Commits it helped with list it as co-author.

Caramel is a personal project and isn't affiliated with Kodak or Fujifilm.
