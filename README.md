[Русская версия](README.ru.md)

# Tidy

A macOS menu bar app that shows how much space your video editors' caches take and clears them without touching your footage or projects.

![Tidy logo](assets/tidy.png)

## Features

- Shows the cache of CapCut, Adobe Premiere Pro and After Effects, editor by editor. For CapCut it also lists project names; project contents are never opened.
- Clean with a swipe, by holding a button, or with two clicks (a setting; also used when Reduce Motion or VoiceOver is on).
- 5 seconds to undo.
- Leaves source footage and project files alone.

## How it stays safe

- Only cache folders on a built-in allowlist can be cleaned.
- Items first move to a temporary `.pending` folder next to the cache.
- You can undo for 5 seconds. After that they are deleted permanently.
- Deletions, undos and refusals are logged to `~/Library/Logs/AppCore/deletions.jsonl`.
- While an editor is running, its cache is not cleaned. Adobe's shared Media Cache waits for every Adobe video app that uses it.

## Install

1. Download the zip from [Releases](https://github.com/harikito/tidy/releases) and unzip it.
2. Move `tidy.app` to Applications.

Tidy is not signed with an Apple Developer ID and is not notarized yet, so macOS warns you on first launch. To open it:

- macOS 14: right-click `tidy.app` → **Open** → **Open**.
- macOS 15 and later: try to open the app once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.

## Requirements

macOS 14.0 or later. Apple silicon and Intel.

## Build from source

You need Xcode with a Swift 6 toolchain and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
Scripts/build.sh                              # Release build and zip in build/
swift test --package-path Packages/AppCore    # unit tests
```

`Scripts/build.sh` runs `xcodegen generate` and `xcodebuild`, then signs the app ad hoc.

## Languages

English and Russian. Tidy follows the system language.

## Roadmap

- DaVinci Resolve and Final Cut Pro, after their cache paths are measured.
- Apple notarization later.

## Contact

harikito.dev@gmail.com

## License

No license has been chosen yet.
