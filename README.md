# Chrome

A Mac menu bar app that turns the edges of your trackpad into sliders. Hold **fn** and
slide along an edge to change the volume, move through a Spotify song, scrub a video, go
back to something you copied, or flick through code changes.

This app is not related to the Google Chrome browser.

![Demo of the volume, Spotify, video, brightness, clipboard and diff sliders, double-tap screenshots, and the settings](docs/demo.webp)

## Features

- Up to four sliders, one on each edge, for volume, Spotify, video, or the brightness
  of the screen or keyboard
- A clipboard slider with the last 10 things you copied. Lift to use one again. They are
  kept in memory only, and private items from password managers are skipped
- A diff slider that flicks through the uncommitted changes in your latest Claude Code
  project. It only reads, and needs git. Tap to open a change in VS Code
- A timeline slider that moves the playhead frame by frame in Final Cut Pro, iMovie,
  Premiere Pro, DaVinci Resolve, CapCut and QuickTime Player
- Double-tap the middle of the trackpad for a screenshot
- Tap a Spotify or video slider to play or pause
- At the start of a song, slide back again to go to the previous one
- Flick to glide, with haptic ticks along the way
- The macOS volume bar, or a liquid glass bar with the song cover, title and time
- Tells you when there is a new version and installs it for you
- Settings for the hold key, strip size, sensitivity, glide, haptics, color and more

## Install

Needs macOS 13 or later. Liquid glass needs macOS 26 or later; older versions get a blur.

1. Download the Chrome zip from the
   [latest release](https://github.com/gurshh-rain/macbook_chrome/releases/latest) (Apple
   silicon only) and unzip it.
2. Move `Chrome.app` to Applications and open it.
3. The app isn't notarized by Apple, so macOS blocks it the first time. Go to
   System Settings → Privacy & Security and click **Open Anyway**.

### Build it yourself

Needs Apple's Command Line Tools (`xcode-select --install`).

```
./build.sh             # builds build/Chrome.app
./build.sh --install   # also copies it to /Applications and opens it
```

## Permissions

| For | What to allow |
| --- | --- |
| The macOS volume bar, ignoring clicks while sliding, screenshots, the timeline slider | Accessibility |
| Spotify, QuickTime and browser video | Automation (macOS asks the first time) |
| Clipboard slider | Paste from other apps: set Chrome to Allow |
| Code changes in a project on your Desktop or in Documents | Access to that folder (macOS asks the first time) |
| Video in Google Chrome | View → Developer → Allow JavaScript from Apple Events |
| Video in Safari | Settings → Developer → Allow JavaScript from Apple Events |

The JavaScript setting also lets other apps you have allowed to control the browser run
code in your web pages.

Rebuilding or updating the app means allowing Accessibility again.

## Good to know

- Reading the trackpad and its haptics uses private Apple frameworks. A macOS update could
  break them, and the app can't go on the App Store.
- The timeline slider presses the left and right arrow keys, so it needs the editor's usual
  shortcuts, and the timeline or viewer has to be selected.
- Netflix, live streams and some embedded videos can't be scrubbed.

## Development

```
swift run Checks                # tests; briefly changes the volume, then restores it
swift tools/make-icons.swift    # rebuilds the icons from Resources/logo.png
```

## License

This app is released under the [MIT License](LICENSE).

The liquid glass bar is based on code from
[Isle](https://github.com/matthewhamilton3141/isle), copyright (c) 2026 Matthew Hamilton,
also under the MIT License. Its full text is in
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

Spotify, Google Chrome, Safari and QuickTime are trademarks of their owners. This app is not
affiliated with or endorsed by them. The Spotify logo is not included here; the app reads it
from the copy of Spotify installed on your Mac.
