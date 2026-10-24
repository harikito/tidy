# Editors: cache path survey (read-only)

- Date: 2026-10-24 14:38:01
- macOS: 27.0.1 (26A434)
- Script: `Scripts/measure-editors.sh`

## Installed apps

```
- `/Applications/Adobe Media Encoder 2026/Adobe Media Encoder 2026.app`: id=com.adobe.ame.application.26 version=26.5.2
- `/Applications/Adobe Premiere Pro 2026/Adobe Premiere Pro 2026.app`: id=com.adobe.PremierePro.26 version=26.5.2
- `/Applications/Adobe Activation Tool.app`: id=app.macked.Adobe-Activation-Tool version=1.2.5
- `/Applications/Adobe Downloader.app`: id=com.x1a0he.macOS.Adobe-Downloader version=2.2.0
```

Adobe / Blackmagic folders in /Applications:

```
/Applications/Adobe Activation Tool.app
/Applications/Adobe Creative Cloud
/Applications/Adobe Downloader.app
/Applications/Adobe Media Encoder 2026
/Applications/Adobe Premiere Pro 2026
```

## Adobe (Premiere Pro, After Effects)

- FOUND   Common root: `~/Library/Application Support/Adobe/Common` — 339M
- FOUND   Media Cache Files: `~/Library/Application Support/Adobe/Common/Media Cache Files` —  92M
- FOUND   Media Cache (DB): `~/Library/Application Support/Adobe/Common/Media Cache` —  76K
- FOUND   Peak files: `~/Library/Application Support/Adobe/Common/Peak Files` — 612K
- FOUND   Caches/Adobe: `~/Library/Caches/Adobe` — 6.5G
- FOUND   AE caches: `~/Library/Caches/Adobe/After Effects` — 6.5G
- FOUND   Premiere app support: `~/Library/Application Support/Adobe/Premiere Pro` —  92K
- missing AE app support: `~/Library/Application Support/Adobe/After Effects`
- missing Media Encoder: `~/Library/Application Support/Adobe/Adobe Media Encoder`
- FOUND   Documents/Adobe: `~/Documents/Adobe` —  22M
- missing Prefs: `~/Library/Preferences/Adobe Premiere Pro Prefs`

### ~/Library/Application Support/Adobe/Common (depth 1)

```
339M	~/Library/Application Support/Adobe/Common
215M	~/Library/Application Support/Adobe/Common/Motion Graphics Templates
 92M	~/Library/Application Support/Adobe/Common/Media Cache Files
 29M	~/Library/Application Support/Adobe/Common/Plug-ins
2.0M	~/Library/Application Support/Adobe/Common/Analyzer Cache Files
612K	~/Library/Application Support/Adobe/Common/Peak Files
252K	~/Library/Application Support/Adobe/Common/Content Authenticity
208K	~/Library/Application Support/Adobe/Common/Metadata Cache
 76K	~/Library/Application Support/Adobe/Common/Media Cache
8.0K	~/Library/Application Support/Adobe/Common/Team Projects Local Hub
4.0K	~/Library/Application Support/Adobe/Common/DVA
  0B	~/Library/Application Support/Adobe/Common/LUTs
  0B	~/Library/Application Support/Adobe/Common/ExportSettings
  0B	~/Library/Application Support/Adobe/Common/Adobe After Effects Audio Previews
```

### ~/Library/Caches/Adobe (depth 1)

```
6.5G	~/Library/Caches/Adobe/After Effects
6.5G	~/Library/Caches/Adobe
 16M	~/Library/Caches/Adobe/CCX Welcome
2.3M	~/Library/Caches/Adobe/TypeSupport
476K	~/Library/Caches/Adobe/Premiere Pro
 72K	~/Library/Caches/Adobe/Color
  0B	~/Library/Caches/Adobe/Fonts
```

### ~/Library/Application Support/Adobe/Premiere Pro (depth 1)

```
 92K	~/Library/Application Support/Adobe/Premiere Pro/26.0
 92K	~/Library/Application Support/Adobe/Premiere Pro
```

Adobe-related dirs in ~/Library/Caches and Application Support (names only):

```
~/Library/Application Support/Adobe
~/Library/Application Support/Adobe Downloader
~/Library/Application Support/com.adobe.dunamis
~/Library/Caches/Adobe
~/Library/Caches/Adobe Camera Raw 2
~/Library/Caches/com.adobe.AdobeCRDaemon
~/Library/Caches/com.adobe.AdobeCRDaemon
~/Library/Caches/com.adobe.AdobeIPCBroker
~/Library/Caches/com.adobe.AdobeIPCBroker
~/Library/Caches/com.adobe.AfterEffects.application
~/Library/Caches/com.adobe.AfterEffects.application
~/Library/Caches/com.adobe.PremierePro.26
~/Library/Caches/com.adobe.PremierePro.26
~/Library/Caches/com.adobe.acc.AdobeCreativeCloud
~/Library/Caches/com.adobe.acc.AdobeCreativeCloud
~/Library/Caches/com.adobe.acc.AdobeDesktopService
~/Library/Caches/com.adobe.acc.AdobeDesktopService
~/Library/Caches/com.adobe.acc.HEXHelper
~/Library/Caches/com.adobe.acc.HEXHelper
~/Library/Caches/com.adobe.acc.HEXHelper.GPU
~/Library/Caches/com.adobe.acc.HEXHelper.GPU
~/Library/Caches/com.adobe.acc.HEXHelper.Renderer
~/Library/Caches/com.adobe.acc.HEXHelper.Renderer
~/Library/Caches/com.adobe.ccd.helper
~/Library/Caches/com.adobe.ccd.helper
~/Library/Caches/com.x1a0he.macOS.Adobe-Downloader
```

## DaVinci Resolve

- missing Resolve support: `~/Library/Application Support/Blackmagic Design/DaVinci Resolve`
- missing Default CacheClip: `~/Movies/CacheClip`
- missing Library CacheClip: `~/Library/Application Support/Blackmagic Design/DaVinci Resolve/CacheClip`
- missing ProxyMedia: `~/Movies/ProxyMedia`
- missing Library caches: `~/Library/Caches/Blackmagic Design`
- missing Caches (bundle id): `~/Library/Caches/com.blackmagic-design.DaVinciResolve`
- missing Preferences plist: `~/Library/Preferences/com.blackmagic-design.DaVinciResolve.plist`
- missing Shared DaVinci: `/Library/Application Support/Blackmagic Design/DaVinci Resolve`

Blackmagic dirs (names only; project DB never sized or opened):

```
```

## Final Cut Pro

- missing App Support: `~/Library/Application Support/Final Cut Pro`
- missing Caches (bundle id): `~/Library/Caches/com.apple.FinalCut`
- missing Preferences plist: `~/Library/Preferences/com.apple.FinalCut.plist`
- missing Containers: `~/Library/Containers/com.apple.FinalCut`
- missing Group container: `~/Library/Group Containers/group.com.apple.FinalCut`
- missing Movies/Final Cut Backups: `~/Movies/Final Cut Backups`

Library bundles (.fcpbundle) — top-level size only; contents not opened:

```
```

Mounted volumes (possible external scratch / library locations):

```
Macintosh HD
Recovery
```

Spotlight counts of project files (paths not listed):

```
*.fcpbundle: 0
*.prproj: 14
*.aep: 1
*.drp: 0
```
