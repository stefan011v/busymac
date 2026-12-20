# BusyMac

A tiny macOS menu bar app that shows how busy your Mac is: CPU, GPU, memory, disk and battery, as percentages, always in view.

![BusyMac in the menu bar](docs/menubar-labels.png)

![Icon style](docs/menubar-icons.png)

- **Lightweight.** Native Swift and AppKit, no dependencies, about 13 MB of memory.
- **Private.** No network access, no analytics. It only reads counters macOS already keeps.
- **Universal.** Runs natively on Apple Silicon and Intel, macOS 13 Ventura or later.

## Features

- **CPU, GPU, memory, disk and battery** in the menu bar. Choose which ones to show.
- **Memory shows** either memory used (like Activity Monitor's "Memory Used") or **memory pressure**, colored by the system's own pressure level.
- **Disk shows** used space (%), free space (e.g. `64 GB`) or live **read/write activity** (e.g. `R 24M  W 3.1M`).
- **Three styles:** label and value, value only, or icon and value. Three text sizes.
- **Highlights high usage** in orange or red, with adjustable thresholds.
- **Details menu** with exact figures: memory in GB, disk used, free and total, disk speed, and battery charging state.
- **Refresh interval** of 1, 2, 5 or 10 seconds, and **launch at login**.
- **7 languages:** English, Srpski, Deutsch, Français, Español, Italiano and Русский. It follows your system language or a language you pick.

![Settings](docs/settings.png)

## Install

1. Download `BusyMac-<version>.dmg` from [Releases](../../releases).
2. Open it and drag **BusyMac** to **Applications**.
3. Launch BusyMac. It lives in the menu bar and has no Dock icon.

To open **Settings**, click BusyMac in the menu bar and choose *Settings…* (⌘,), or open the app again from Applications or Spotlight while it is running.

> If macOS says the app cannot be verified, that release was not notarized. Open **System Settings → Privacy & Security**, scroll down and click **Open Anyway** next to the BusyMac message.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/stefan011v/busymac.git
cd busymac
./build.sh            # build/BusyMac.app
./build.sh install    # build, copy to /Applications and launch
./build.sh dmg        # build/BusyMac-<version>.dmg
```

`build.sh` signs with the first **Developer ID Application** certificate in your keychain, then falls back to **Apple Development**, then to ad-hoc signing. You can choose a certificate with `SIGN_IDENTITY="..." ./build.sh`.

To notarize the DMG, store your credentials once:

```sh
xcrun notarytool store-credentials busymac --apple-id <apple-id> --team-id <team-id>
```

After that, `./build.sh dmg` submits the DMG to Apple, waits for approval and staples the ticket.

## How it measures

| Metric | Source |
|---|---|
| CPU | `host_processor_info`, change in busy vs. idle ticks across all cores |
| GPU | `Device Utilization %` from the `IOAccelerator` driver statistics |
| Memory used | `host_statistics64`: app memory + wired + compressed |
| Memory pressure | `kern.memorystatus_level` and `kern.memorystatus_vm_pressure_level` |
| Disk space | Startup volume capacity. Space macOS can free on its own counts as free, as in Finder |
| Disk activity | Byte counters of all `IOBlockStorageDriver` devices |
| Battery | IOKit power sources |

The GPU and memory pressure values come from interfaces Apple does not document. They work on current macOS, but a future update could change them.

## Translations

All strings live in [`tools/translations.py`](tools/translations.py). Run it to regenerate `Resources/*.lproj`. Corrections from native speakers and new languages are very welcome. Open a pull request.

## Project layout

```
Sources/
  main.swift            app entry point
  AppDelegate.swift     menu bar item, menu, refresh loop
  Metrics.swift         CPU, GPU, memory, disk and battery readings
  Settings.swift        saved preferences
  SettingsView.swift    Settings window (SwiftUI)
  Localization.swift    in-app language switching
Resources/              app icon and translations
tools/                  icon generator and translation source
build.sh                build, sign, package and notarize
```

## License

[MIT](LICENSE)
