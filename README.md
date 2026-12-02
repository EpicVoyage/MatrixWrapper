# Matrix Fixed

A wrapper for the [Matrix screensaver](https://github.com/monroewilliams/MatrixDownload) by Monroe Williams that fixes
random black screens on macOS. It runs the original, unmodified Matrix.saver and hooks the Matrix's `animateOneFrame`
at runtime to correct the Metal layer's `contentsScale` before each frame.

## The Problem

On a multi-monitor setup, Matrix 1.1.5 randomly left 1 or both of my screens black.

On the black display, Matrix was still running normally: 60 frames drawn every 2 seconds, the same as the working
display. The difference was that its Metal layer had a `contentsScale` of 0, so every frame was scaled down to nothing.

macOS sometimes attaches the screensaver view to its window before the window is on a screen, and the layer picks up a
scale of 0. AppKit only corrects the scale when the window's backing scale changes. On my 1x display that never happens,
so the layer stays at 0 for the whole run.

## The Fix

`MatrixFixed.m` loads Matrix.saver from inside its own bundle and hands out real Matrix views, so Matrix runs as
usual. It hooks Matrix's `animateOneFrame` with a check: if the layer's `contentsScale` doesn't match its window's
`backingScaleFactor`, it resets it.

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

Matrix's own settings sheet still works. When the fix resets a layer, it logs a line you can see with:

```sh
log show --last 1h --predicate 'subsystem == "matrixfixed"'
```

## Building

You need the Xcode command line tools (`xcode-select --install`).

```sh
./build.sh
```

The script uses the copy of Matrix.saver in this repo, or another copy if you pass its path. It checks that Matrix.saver
still has its original signature, builds a universal bundle, signs it ad hoc, and zips it for release. The results are
`build/MatrixFixed.saver` and `build/MatrixFixed.zip`.

## Limits

- **Testing.** I've run this for a week on 2 systems, with and without Retina. I saw 1 black screen in that time and couldn't
  reproduce it, so there may be a second, rarer cause.
- **Other Matrix bugs are untouched.** On my Mac, Matrix's settings don't stick between visits to the settings sheet.

## License

Everything in this repo except `Matrix.saver` is under the MIT License. See `LICENSE`.

`Matrix.saver` is Copyright 2003-2025 Monroe Williams. It's included unmodified, with its original signature, and
isn't covered by the MIT License.
