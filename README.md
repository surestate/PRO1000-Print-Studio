# PRO-1000 Print Studio

Noah Kalina's Print Studio (https://github.com/kalinaworld/Print-Studio, MIT), adapted for the Canon
imagePROGRAF PRO-1000. Canon driver handling follows Print Lab by Yannick Pulver (MIT).

STATUS: not yet compiled or tested on a Mac or a printer.

## Needs
- macOS 13 or newer, Xcode command line tools (`xcode-select --install`)
- The PRO-1000 added in System Settings with Canon's IJ driver (not AirPrint)
- ICC profiles for your papers in ~/Library/ColorSync/Profiles

## Build
    cd path/to/PRO1000-Print-Studio
    bash build.sh --open

## Before using good paper
1. Use "Preview PDF" to check layout (uses no ink).
2. In the Papers window, check each profile is paired with the right Canon media type.
3. Print one A4 test with a file you know well and compare it with a print from Professional Print & Layout.
   This confirms colour is not being converted twice.

## What changed
- Sheets: A4, A3, A3+, A2
- Media types, page names and margins are read from the installed Canon driver
- Driver colour correction off; the app converts to the paper profile
- Epson-only switches removed; ink tank names read from the printer

## Print archive
Saved in ~/Pictures/PRO-1000 Print History: one folder per print with the original file (never compressed),
a copy of the paper profile and a thumbnail. Settings are kept in
~/Library/Application Support/PRO1000Print/prints.json. Back up both (Time Machine covers them).

## Digital negatives

The Negative tab prints a file that is already inverted, flipped and curved. No colour conversion,
resampling or tone changes happen in the app. Output is A4 DCFilm, manual feed, either exactly
8 x 10 in, 4-up (2 x 2 inside 8 x 10 in, with a gap for tape, for tests on one coated sheet), or at the file's own size. The driver has no equivalent of Professional Print & Layout's
"Hard Tone", so compare step wedges before trusting an existing curve.

Negative log (button on the Negative tab): add one or more results to each printed negative, with
exposure, chemistry, comments and a photo or scan. Saved as results.json and results.txt in that
negative's history folder.

Black border: for hand-coated prints the picture can be made smaller by a set number of mm per side,
keeping its own shape. The app shows the size of the window to tape.

- Fit / Full bleed / Custom / Half sheet (top, bottom, left or right, leaves the other half free, 0.5 in gap)
- In Half sheet, the photo fills the half by default. Type W or H, or drag a corner, for an exact size; Fill half resets it
- Position buttons for Fit and Custom
- Crop marks (not available in Full bleed)

## Gamut warning and intent suggestion

- Under Color, "Show colors the paper can't print" paints the colors the chosen paper cannot reproduce magenta on the
  page preview, using the intent and black point setting you have selected. The line under the preview says how much
  of the photo that is.
- The app also checks every photo against the selected paper with Relative Colorimetric. When a lot of it is out of
  gamut it suggests Perceptual, but only if that paper's Perceptual table really renders those colors differently from
  Relative. If it doesn't, it says so instead of suggesting a switch that would change nothing. It also nudges you off
  Saturation and Absolute for photos, and off Perceptual when almost everything fits.
- The check runs on a reduced copy of the preview, so it is quick. It follows the Brightness slider.

## Brightness, contrast and saturation

Three sliders under Color, each -50 to +50, all applied to the print and the preview (and so to the soft proof).
Brightness lifts or darkens the midtones. Contrast adds (or removes) an S-curve. Brightness and contrast keep pure
black and white where they are, so nothing clips. Saturation scales color strength, +50 doubling it and -50 halving it.
They are saved with each print, so Print again restores them, and each photo starts at 0.

Under the gamut note, "Fit colors to paper" looks for the gentlest Saturation setting (never lower than -35) that
leaves 5% or less of the photo outside what the paper can print, then moves the slider there. It is a global change,
so for a photo with a few very vivid colors, easing just those in Photoshop will look better.

## Soft proof

Under Color, "Soft proof: show how it will print" shows the page preview as the chosen paper and intent will render
it. It runs the same photo-to-paper conversion the print uses, then shows those paper values on your screen, so it
follows the intent, black point compensation, brightness and paper you have selected.

"Simulate paper white and black" also keeps the paper's own white and black. Without it, paper white is shown as
screen white. With it, a matte paper looks flatter and slightly warmer, closer to the real print. A screen still can't
show everything about a print (surface, texture, light), so treat it as a guide and not a proof.

The gamut overlay works on top of the soft proof.

## Paper-free color check

    python3 check_color_pipeline.py

Pushes a patch chart through the same print filters a real job uses, writes the result to a file instead of
the printer, and compares the colors. Uses no ink or paper. Report goes to color-check.txt.

## Test without wasting paper

"Preview PDF" renders exactly what would be sent and opens it in Preview. Nothing is printed.

## Version numbers

The About box shows "Version 0.2 (57)". The first number is the version, the one in parentheses is the build.

- Build: set by build.sh to the number of commits, so it goes up on its own with every change.
- Version: set by hand in Info.plist (`CFBundleShortVersionString`). Change it when you announce something new.

To put out a new version:

1. Change `CFBundleShortVersionString` in Info.plist (for example 0.1 to 0.2) and commit it to main.
2. On GitHub, open Releases > Draft a new release, create the tag `v0.2` on main, and write a few lines on
   what changed. People who fork or download the app can then tell which version they have.

## Files

- Sources/P900Print: the app (SwiftUI)
- Sources/CLcms2: Little CMS (MIT license) plus a small shim
- Sources/CCups: a small shim so the app can call the Mac's print library (CUPS) directly
- Photoshop: a droplet script that sends the open image to the app

## Support

This is a fork of Noah Kalina's free Print Studio. If you enjoy it, consider collecting a print from [shop.noahkalina.com](https://shop.noahkalina.com).

## License

MIT, see [LICENSE](LICENSE). Print Lab (LICENSE-PrintLab.txt) is MIT, Yannick Pulver. Little CMS in Sources/CLcms2 keeps its own MIT license (LICENSE-lcms2.txt).
