# Matrix Fixed

A wrapper for the [Matrix screensaver](https://github.com/monroewilliams/MatrixDownload) by Monroe Williams that fixes
random black screens and lost settings on macOS. It runs the original, unmodified Matrix.saver and hooks a few of
its methods at runtime.

## The Problem

On a multi-monitor setup, Matrix 1.1.5 randomly left 1 or both of my screens black.

On the black display, Matrix was still running normally: 60 frames drawn every 2 seconds, the same as the working
display. The difference was that its Metal layer had a `contentsScale` of 0, so every frame was scaled down to nothing.

macOS sometimes attaches the screensaver view to its window before the window is on a screen, and the layer picks up a
scale of 0. AppKit only corrects the scale when the window's backing scale changes. On my 1x display that never happens,
so the layer stays at 0 for the whole run.

Matrix's settings didn't stick either. They stayed while System Settings was open, but after I quit it, the settings
sheet and the screensaver were back to the defaults. Matrix saves through `ScreenSaverDefaults` and calls
`synchronize`, which returns success, but none of the values reach the preferences store. A second
`ScreenSaverDefaults` object for the same module can't see them, so it appears that macOS drops the writes.

## The Fix

`MatrixFixed.m` loads Matrix.saver from inside its own bundle and hands out real Matrix views, so Matrix runs as
usual. It makes 3 changes:

- **Black screens.** It hooks Matrix's `animateOneFrame` with a check: if the layer's `contentsScale` doesn't match
  its window's `backingScaleFactor`, it resets it.
- **Settings.** It replaces Matrix's `defaults` with a plain `NSUserDefaults` suite named
  `io.github.epicvoyage.matrixfixed`. Matrix's save and load code is unchanged. The suite needs its own name because
  macOS reads old per-host settings under Matrix's name first, so they would override anything you save.
- **Stale settings.** Matrix only reads its settings when a view is created, and macOS can create one before you save.
  The wrapper checks again when the screensaver starts, and rebuilds the view if the settings changed.

The Options window also shows the wrapper's version instead of Matrix's, so you can tell which build you have.

Since the developer hasn't taken on the issue, I'm releasing this workaround. If the original screensaver is fixed,
expect this repo to disappear.

## Installing

It needs macOS 14 or later, on Apple silicon or Intel.

1. Download `MatrixFixed.zip` from the Releases page and unzip it.
2. Copy `MatrixFixed.saver` to `~/Library/Screen Savers`.
3. Move `Matrix.saver` out of `~/Library/Screen Savers` if you have it. Both contain the same Matrix classes, and
   System Settings loads every installed screensaver for its previews, so having both installed can mix them up.
4. Pick **Matrix Fixed** in System Settings > Screen Saver. It isn't notarized, so macOS will ask you to allow it once
   under System Settings > Privacy & Security.

The first run starts from Matrix's defaults, so set your options once. When the fix resets a layer, it logs a line you
can see with:

```sh
/usr/bin/log show --last 1h --predicate 'subsystem == "matrixfixed"'
```

## Building

You need the Xcode command line tools (`xcode-select --install`).

```sh
./build.sh
```

The script uses the copy of Matrix.saver in this repo, or another copy if you pass its path. It checks that Matrix.saver
still has its original signature, builds a universal bundle, signs it ad hoc, and zips it for release. The results are
`build/MatrixFixed.saver` and `build/MatrixFixed.zip`.

`./test.sh` checks the wrapper against the real Matrix.saver, outside System Settings. It builds its own copy in a
temporary folder, so `build/` isn't touched.

## Limits

- **Testing.** I've run the black screen fix for several weeks. I saw another black screen in that time and couldn't
  reproduce it, so there may be a second, rarer cause.
- **Old Settings.** Settings saved by Matrix itself, or by the 1.1.5-beta release of this wrapper, aren't carried over.
- **Not Notarized.** Sorry, I have not notarized this binary as a registered developer so MacOS requires you to install,
  visit `System Settings` -> `Wallpaper` -> `Screen Saver...`, not delete, visit the bottom of "Privacy & Security",
  approve this, then return to `Wallpaper` -> `Screen Saver...`.
- **Preview Broken After Changing Settings.** MacOS bug. After saving the screen saver's options, the "preview" pane remains
  black until you close System Settings and come back. Does not affect normal screen saver operation.
- **Odd Settings Sequence Breaks** Another MacOS bug. `System Settings` -> `Wallpaper` -> `Screen Saver...` ->
  `Options...` -> `OK` (close Options) -> `Done` (Close Screen Saver) -> `Screen Saver...` -> `Options...` doesn't work.
  Close System Settings and come back.

## License

Everything in this repo except `Matrix.saver` is under the MIT License. See `LICENSE`.

`Matrix.saver` is Copyright 2003-2025 Monroe Williams. It's included unmodified, with its original signature, and
isn't covered by the MIT License.
