# Kotatsu for iPhone & Mac

**This folder is the iPhone and Mac app.** It's a native SwiftUI app, written from scratch, and it's completely separate from the Android app in [`../app/`](../app/). It doesn't use any of the Android or Gradle files in the repo root.

- **iPhone:** iOS 17 or newer.
- **Mac:** Apple-silicon Macs, built from the same project with Mac Catalyst.

## Download

You don't need to build it yourself. The latest builds are on the [**iPhone app (latest)** release](https://github.com/tdm26/KotatsuApp-P/releases/tag/ios-latest):

- **`Kotatsu.ipa`**: the iPhone app. It's unsigned, so install it with Sideloadly or AltStore.
- **`Kotatsu-Mac.zip`**: the Mac app. Unzip it and run `xattr -cr Kotatsu.app` in Terminal before opening it the first time.

The [iPhone app workflow](../.github/workflows/ios.yml) runs the tests and rebuilds both files on every push that changes this folder.

## What's in this folder

| Path | What it's for |
|---|---|
| `Kotatsu.xcodeproj` | The Xcode project. Open this. |
| `Kotatsu/` | The app's source code, grouped by feature. |
| `Kotatsu/Sources/` | The manga sites the app reads from (MangaDex, WordPress/Madara-style sites, user-added sites and others). |
| `Kotatsu/Resources/sites.json` | The generated list of supported sites. |
| `Kotatsu/Reader/`, `Library/`, `History/`, `Downloads/`, `Updates/` … | Reader, library, reading history, offline downloads, new-chapter updates and the other screens. |
| `KotatsuWidget/` | The home screen widget and the downloads Live Activity. |
| `KotatsuTests/` | Unit tests, with saved sample site responses in `Fixtures/`. |
| `Config/` | `Info.plist` and entitlements for the app and the widget. |
| `scripts/generate_sites.py` | Regenerates `sites.json` from a checkout of the kotatsu-parsers library. |

## Build it yourself

Open `Kotatsu.xcodeproj` in Xcode on a Mac and run the `Kotatsu` scheme. From the repository root on the command line:

```sh
# iPhone simulator
xcodebuild -project ios/Kotatsu.xcodeproj -scheme Kotatsu -sdk iphonesimulator build

# Tests
xcodebuild test -project ios/Kotatsu.xcodeproj -scheme Kotatsu -destination 'platform=iOS Simulator,name=iPhone 16'
```

For the Mac build, see the `mac` job in [`ios.yml`](../.github/workflows/ios.yml).

## License

The iPhone/Mac app and the Android app are both distributed under the repository's GPLv3 license. See the root [`LICENSE`](../LICENSE) and [`README.md`](../README.md) for the project notices and content disclaimer.
