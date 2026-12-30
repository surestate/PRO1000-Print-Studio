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
