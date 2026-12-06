# Kotatsu for iPhone, Mac and Android

[![Download for iPhone](https://img.shields.io/badge/Download-iPhone%20app%20(.ipa)-0A84FF?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/tdm26/KotatsuApp-P/releases/download/ios-latest/Kotatsu.ipa)
[![Download for Mac](https://img.shields.io/badge/Download-Mac%20app%20(.zip)-555555?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/tdm26/KotatsuApp-P/releases/download/ios-latest/Kotatsu-Mac.zip)
[![Download for Android](https://img.shields.io/badge/Download-Android%20app%20(.apk)-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/tdm26/KotatsuApp-P/releases/download/ios-latest/Kotatsu-Android.apk)

Tap a button to download the newest build. Install the iPhone app with Sideloadly or AltStore. For the Mac app (Apple-silicon Macs only), unzip it and run `xattr -cr Kotatsu.app` in Terminal before opening it the first time. On Android, open the APK and allow installing from your browser or Files app when asked. [All release details](https://github.com/tdm26/KotatsuApp-P/releases/tag/ios-latest)

> [!IMPORTANT]
> In light of recent challenges — including threating actions from Kakao Entertainment Corp and upcoming Google’s
> [new sideloading policy](https://f-droid.org/ru/2025/10/28/sideloading.html) — we’ve made the difficult decision to shut down Kotatsu and end its support. We’re deeply grateful
> to everyone who contributed and to the amazing community that grew around this project.

## What's in this repo

This is a personal fork of Kotatsu that holds **two separate apps side by side**. They share the name and the GPLv3 license, but not code: each one builds on its own.

| Part | Folder | What it is |
|---|---|---|
| 📱💻 **iPhone & Mac app** | [`ios/`](ios/) | A native SwiftUI app for iPhone (iOS 17+). The same project also builds a Mac app for Apple-silicon Macs (Mac Catalyst). See [`ios/README.md`](ios/README.md). |
| 🤖 **Android app** | [`app/`](app/) | The original Kotatsu Android app (Kotlin), built with the Gradle files in the repo root. See [`app/README.md`](app/README.md). |

### Download

Ready-to-install iPhone and Mac builds are on the [**iPhone app (latest)** release](https://github.com/tdm26/KotatsuApp-P/releases/tag/ios-latest):

- **`Kotatsu.ipa`** is the iPhone app. It's unsigned, so install it with Sideloadly or AltStore.
- **`Kotatsu-Mac.zip`** is the Mac app, for Apple-silicon Macs only. Unzip it and run `xattr -cr Kotatsu.app` in Terminal before opening it the first time.

- **`Kotatsu-Android.apk`** is the Android app.

GitHub Actions rebuilds the iPhone and Mac files whenever something in `ios/` changes, and the Android APK whenever something in `app/` changes.

### How to build

- **iPhone / Mac:** open `ios/Kotatsu.xcodeproj` in Xcode on a Mac and run the `Kotatsu` scheme. From the command line: `xcodebuild -project ios/Kotatsu.xcodeproj -scheme Kotatsu -sdk iphonesimulator build`.
- **Android:** open the repo root in Android Studio, or run `./gradlew assembleDebug` from the root. More detail is in [`DEVELOPMENT_GUIDE.md`](DEVELOPMENT_GUIDE.md).

### Everything else at the top level

| Path | What it's for |
|---|---|
| `build.gradle`, `settings.gradle`, `gradle.properties`, `gradle/`, `gradlew`, `gradlew.bat` | Gradle build setup for the **Android** app only. The iPhone/Mac app doesn't use them. |
| [`docs/`](docs/) | Notes and plans: the iPhone port plan, site health audits, repair recipes, kids protection and data safety. |
| [`scripts/`](scripts/) | Helper scripts, such as the PowerShell audit of the parser library's sources. |
| [`metadata/`](metadata/) | Store listing text and screenshots for the **Android** app (F-Droid format). |
| [`.github/`](.github/) | The iPhone/Mac build workflow ([`workflows/ios.yml`](.github/workflows/ios.yml)) and issue templates. |
| [`DEVELOPMENT_GUIDE.md`](DEVELOPMENT_GUIDE.md) | How to set up and build the Android app and its parser library. |
| [`PROJECT_STATE.md`](PROJECT_STATE.md) | Running log of where the work stands. |
| `CONTRIBUTING.md`, `LICENSE`, `.editorconfig`, `.weblate`, `.idea/` | Upstream project files: contribution notes, the GPLv3 license, and editor and translation settings. |

Everything below this line is the original upstream Kotatsu README, which describes the Android app.

---

<div align="center">

**[Kotatsu](https://github.com/KotatsuApp/Kotatsu) is a free and open-source manga reader for Android with built-in
online content sources.**

![Android 6.0](https://img.shields.io/badge/android-6.0+-brightgreen) [![Sources count](https://img.shields.io/badge/dynamic/yaml?url=https%3A%2F%2Fraw.githubusercontent.com%2FKotatsuApp%2Fkotatsu-parsers%2Frefs%2Fheads%2Fmaster%2F.github%2Fsummary.yaml&query=total&label=manga%20sources&color=%23E9321C)](https://github.com/KotatsuApp/kotatsu-parsers) [![weblate](https://hosted.weblate.org/widgets/kotatsu/-/strings/svg-badge.svg)](https://hosted.weblate.org/engage/kotatsu/) [![Discord](https://img.shields.io/discord/898363402467045416?color=5865f2&label=discord)](https://discord.gg/NNJ5RgVBC5) [![Telegram](https://img.shields.io/badge/chat-telegram-60ACFF?)](https://t.me/kotatsuapp) [![License](https://img.shields.io/github/license/KotatsuApp/Kotatsu)](https://github.com/KotatsuApp/Kotatsu/blob/devel/LICENSE)

### Main Features

<div align="left">

* Online [manga catalogues](https://github.com/KotatsuApp/kotatsu-parsers) (with 1200+ manga sources)
* Search manga by name, genres and more filters
* Favorites organized by user-defined categories
* Reading history, bookmarks and incognito mode support
* Download manga and read it offline. Third-party CBZ archives are also supported
* Clean and convenient Material You UI, optimized for phones, tablets and desktop
* Standard and Webtoon-optimized customizable reader, gesture support on reading interface
* Notifications about new chapters with updates feed, manga recommendations (with filters)
* Integration with manga tracking services: Shikimori, AniList, MyAnimeList, Kitsu
* Password / fingerprint-protected access to the app
* Automatically sync app data with other devices on the same account
* Support for older devices running Android 6.0+

</div>

### iPhone & Mac

The iPhone and Mac app lives in [`ios/`](ios/). See [What's in this repo](#whats-in-this-repo) at the top of this page.

### In-App Screenshots

<div align="center">
    <img src="./metadata/en-US/images/phoneScreenshots/1.png" alt="Mobile view" width="250"/>
    <img src="./metadata/en-US/images/phoneScreenshots/2.png" alt="Mobile view" width="250"/>
    <img src="./metadata/en-US/images/phoneScreenshots/3.png" alt="Mobile view" width="250"/>
    <img src="./metadata/en-US/images/phoneScreenshots/4.png" alt="Mobile view" width="250"/>
    <img src="./metadata/en-US/images/phoneScreenshots/5.png" alt="Mobile view" width="250"/>
    <img src="./metadata/en-US/images/phoneScreenshots/6.png" alt="Mobile view" width="250"/>
</div>

<br>

<div align="center">
    <img src="./metadata/en-US/images/tenInchScreenshots/1.png" alt="Tablet view" width="400"/>
    <img src="./metadata/en-US/images/tenInchScreenshots/2.png" alt="Tablet view" width="400"/>
</div>

### Localization

<a href="https://hosted.weblate.org/engage/kotatsu/">
<img src="https://hosted.weblate.org/widget/kotatsu/horizontal-auto.png" alt="Translation status" />
</a>

**[Kotatsu](https://github.com/KotatsuApp/Kotatsu) is localized in a number of different languages.**<br>
**📌 If you would like to help improve these or add new languages,
please head over to the [Weblate project page](https://hosted.weblate.org/engage/kotatsu/)**

### Contributing

<br>

<a href="https://github.com/KotatsuApp/Kotatsu">
  <picture>
    <source srcset="https://github-readme-stats.vercel.app/api/pin/?username=KotatsuApp&repo=Kotatsu&bg_color=0d1117&text_color=1976d2&title_color=1976d2&icon_color=0877d2&border_radius=10&description_lines_count=2&show_owner=true" media="(prefers-color-scheme: dark)">
    <img src="https://github-readme-stats.vercel.app/api/pin/?username=KotatsuApp&repo=Kotatsu&text_color=1976d2&title_color=1976d2&icon_color=0877d2&border_radius=10&description_lines_count=2&show_owner=true" alt="Kotatsu GitHub Repository">
  </picture>
</a>
<a href="https://github.com/KotatsuApp/Kotatsu-parsers">
  <picture>
    <source srcset="https://github-readme-stats.vercel.app/api/pin/?username=KotatsuApp&repo=Kotatsu-parsers&bg_color=0d1117&text_color=1976d2&title_color=1976d2&icon_color=0877d2&border_radius=10&description_lines_count=2&show_owner=true" media="(prefers-color-scheme: dark)">
    <img src="https://github-readme-stats.vercel.app/api/pin/?username=KotatsuApp&repo=Kotatsu-parsers&text_color=1976d2&title_color=1976d2&icon_color=0877d2&border_radius=10&description_lines_count=2&show_owner=true" alt="Kotatsu-parsers GitHub Repository">
  </picture>
</a><br></br>

</br>

**📌 Pull requests are welcome, if you want:
See [CONTRIBUTING.md](https://github.com/KotatsuApp/Kotatsu/blob/devel/CONTRIBUTING.md) for the guidelines**

### Certificate fingerprints

```plaintext
2C:19:C7:E8:07:61:2B:8E:94:51:1B:FD:72:67:07:64:5D:C2:58:AE
```

```plaintext
67:E1:51:00:BB:80:93:01:78:3E:DC:B6:34:8F:A3:BB:F8:30:34:D9:1E:62:86:8A:91:05:3D:BD:70:DB:3F:18
```

### License

[![GNU GPLv3 Image](https://www.gnu.org/graphics/gplv3-127x51.png)](http://www.gnu.org/licenses/gpl-3.0.en.html)

<div align="left">

You may copy, distribute and modify the software as long as you track changes/dates in source files. Any modifications
to or software including (via compiler) GPL-licensed code must also be made available under the GPL along with build &
install instructions.

</div>

### DMCA disclaimer

<div align="left">

The developers of this application do not have any affiliation with the content available in the app and does not store
or distribute any content. This application should be considered a web browser, all content that can be found using this
application is freely available on the Internet. All DMCA takedown requests should be sent to the owners of the website
where the content is hosted.

</div>
