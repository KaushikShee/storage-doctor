<p align="center">
  <img src="docs/app-icon.png" width="128" alt="Storage Doctor icon">
</p>

<h1 align="center">Storage Doctor</h1>

<p align="center">
  See how much of your Mac is development data, including everything Finder hides.<br>
  Then clean it up safely.
</p>

<p align="center">
  <a href="https://github.com/KaushikShee/storage-doctor/releases/latest/download/Storage-Doctor.dmg"><b>Download for macOS (.dmg)</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/KaushikShee/storage-doctor/releases">All releases</a>
  &nbsp;·&nbsp;
  <a href="#install">How to install</a>
</p>

![Overview: what Finder shows floats above the water, what it hides sits below](docs/screenshots/overview.png)

## What it finds

| | |
|---|---|
| **Node** | Every `node_modules` folder by project, with its heaviest packages, plus npm, pnpm, Yarn and Bun caches |
| **Xcode** | Derived data, simulators, simulator runtimes, device support, archives and exports |
| **Tools** | Docker, Homebrew, CocoaPods, Gradle, pip, uv, Cargo, Go, Flutter, local AI models and more |
| **Build folders** | `.next`, `Pods`, `.build`, Android and Flutter builds inside your projects |
| **Leftovers** | Data that stayed behind after you deleted a project, simulator runtime or app |
| **Large files** | Photos, videos and other big files, hidden ones included |

## Screenshots

The names and sizes below are demo data.

**Node packages.** The fuller the card, the bigger the project. Blue means untouched for 90 days.

![Node packages](docs/screenshots/packages.png)

**Xcode**

![Xcode](docs/screenshots/xcode.png)

**Docker and tools**

![Docker and tools](docs/screenshots/tools.png)

**Leftovers.** Pop a bubble to pick it.

![Leftovers](docs/screenshots/leftovers.png)

**Large files**

![Large files](docs/screenshots/large-files.png)

**Clean up.** You always confirm the exact list first.

![Clean up](docs/screenshots/clean-up.png)

**Dark mode** follows your Mac.

![Scan screen in dark mode](docs/screenshots/scan-dark.png)

![Overview in dark mode](docs/screenshots/overview-dark.png)

## Install

You need macOS 14 or later, on Apple silicon or Intel. The Liquid Glass look needs macOS 26 or later; earlier versions get a frosted look.

1. [Download Storage-Doctor.dmg](https://github.com/KaushikShee/storage-doctor/releases/latest/download/Storage-Doctor.dmg) and open it.
2. Drag **Storage Doctor** into **Applications**.
3. Open it once from Applications. macOS will block it. That is expected; see below.

### Opening it the first time

Storage Doctor is **not signed with an Apple Developer ID and not notarized**, so macOS can't check who made it and stops it the first time.

**macOS 15 or later**

1. Try to open Storage Doctor, then choose **Done** in the warning. Don't choose Move to Trash.
2. Open **System Settings > Privacy & Security** and scroll down to **Security**.
3. Next to the message about Storage Doctor, click **Open Anyway** and confirm.

**macOS 14**

Control-click Storage Doctor in Applications, choose **Open**, then **Open** again.

**Or use Terminal**

```bash
xattr -dr com.apple.quarantine "/Applications/Storage Doctor.app"
```

This removes the download mark from this one app, which skips the check macOS would make. Only do it for a copy you downloaded from this page. You can compare your download with the SHA-256 checksum in the release notes:

```bash
shasum -a 256 ~/Downloads/Storage-Doctor.dmg
```

If you would rather not run an unsigned app, [build it yourself](#build-from-source).

### Permissions

macOS asks before Storage Doctor may look in your Desktop, Documents and Downloads folders. For complete totals, also turn it on in **System Settings > Privacy & Security > Full Disk Access**. That one is optional: without it, some hidden folders such as Docker's are skipped, and the app tells you which.

## How cleanup stays safe

- **A scan only reads.** Nothing is picked for you unless you ask, and then only what goes to the Trash. Data that may hold your work, such as what a deleted app left behind, is never picked for you.
- **You confirm an exact list** of paths and sizes. The list expires after 10 minutes.
- **Files go to the Trash**, and **Put back** returns them. The app never empties the Trash and never falls back to deleting.
- **Each item is checked again right before it moves.** It is skipped if it changed, is open in another app, is protected, or holds files that Git tracks.
- **Finished work stays.** APKs, IPAs, archives, signing files, build products and logs are kept.
- **`node_modules` only moves when the whole project is old:** no file edited, nothing built or installed, and no Git work for 90 days, with a lockfile to install from again. Python environments and CocoaPods are only suggested under the same rule.

> [!WARNING]
> Simulators, simulator runtimes and the npm, uv, pip and CocoaPods caches are removed by their own tools. That skips the Trash and **can't be undone**. A deleted simulator loses its apps and data. These always get their own confirmation.

This is an early version. Keep a backup of anything you can't lose.

## Privacy

Storage Doctor has no account, no analytics and no network code of its own. Scan results and cleanup history stay on your Mac, in `~/Library/Application Support/DevStorage`.

## Build from source

You need Xcode 26 or later.

```bash
git clone https://github.com/KaushikShee/storage-doctor.git
cd storage-doctor
open DevStorage.xcodeproj
```

Press Run in Xcode, or make the DMG yourself:

```bash
./scripts/make-dmg.sh
```

Run the tests. They only use temporary folders:

```bash
cd DevStorageCore && swift test
```

| Folder | What's inside |
|---|---|
| `DevStorage/` | The SwiftUI app |
| `DevStorageCore/` | Scanning, safety rules and cleanup, with tests |
| `scripts/` | Builds the DMG and draws the app icon |

The project was called DevStorage before, so that name is still used in the code.
