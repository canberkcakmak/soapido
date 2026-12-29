<p align="center">
  <img src="assets/mark.png" width="140" alt="">
</p>

<h1 align="center">Soapido</h1>

<p align="center">
  Shows what filled your Mac, what is safe to delete, and how much you would really get back.
</p>

<p align="center">
  <a href="#install"><b>Install</b></a> ·
  <a href="#what-it-does">What it does</a> ·
  <a href="#safety">Safety</a> ·
  <a href="#build-it-yourself">Build it yourself</a>
  · <a href="https://soapido.com">Website</a>
</p>

![Soapido's Overview: disk, memory, what filled the disk and the largest finds](marketing/screens/08-overview.png)

Soapido is a free Mac cleaner that lives in the menu bar. It is made for people whose disk fills up with simulators, build folders, Docker images, AI models and old caches, and who want to know what a file is before they delete it.

## Install

[Download the disk image](https://soapido.com/downloads/Soapido.dmg), or use [Homebrew](https://brew.sh):

```sh
brew install --cask canberkcakmak/tap/soapido
```

Homebrew asks once whether you trust this source; answer `y`.

Needs macOS 14 or later on a Mac with Apple silicon. The app is signed and notarized, and updates itself.

## What it does

| | |
|---|---|
| **What filled the disk** | Measures the disk once a day and names the folders that grew since yesterday or last week. |
| **Cleanup** | Caches, Xcode leftovers, simulators, Android emulators, Docker, browser data, AI tools and their models, build folders of projects you have not touched for a week, the Trash and old device backups. |
| **Free memory** | Lists what is running and not used by anyone, such as a simulator left on, and closes what you approve. Shows the memory before and after. |
| **Disk space** | A map of the disk, large and old files, and real duplicates. |
| **Applications** | Removes an app together with what it left behind. Shows what starts by itself and who signed it. |
| **Tools** | Which app talks to whom on the network, macOS maintenance tasks, and a record of everything Soapido removed. |

The interface is available in 12 languages.

<p>
  <img src="marketing/screens/02-cleanup-ai.png" width="49%" alt="The Cleanup page with AI tools open">
  <img src="marketing/screens/04-disk.png" width="49%" alt="The map of the disk">
</p>

## Safety

- **Nothing is deleted until you approve the list.** Each item is on it, with its size and what you lose.
- **Files go to the Trash by default.** Docker data and simulators cannot be restored, and the list says so.
- **Sizes are what you would get back.** Cloned files, hard links, sparse files and files that are only in iCloud are not counted as gains.
- **Items are checked again right before removal.** If a file changed or an app was opened since the scan, it is skipped.
- **Nothing leaves your Mac.** There is no account and no analytics. The app only asks soapido.com for updates, and you can turn that off.

Soapido asks for Full Disk Access because macOS hides many caches and app leftovers without it. You can skip it; the app then says which folders it could not read.

## Build it yourself

You need Xcode with Swift 6. There is no Xcode project; everything builds from the command line.

```sh
swift build --package-path CleanerKit
swift test --package-path CleanerKit
./scripts/build-app.sh debug     # writes build/Soapido.app
```

macOS ties permissions to the app's signature. To keep them between builds, sign with your own team:

```sh
SOAPIDO_TEAM_ID=YOURTEAMID ./scripts/build-app.sh debug
```

| Folder | |
|---|---|
| `CleanerKit/Sources/CleanerKit` | Measuring, finding and removing. No dependencies. |
| `CleanerKit/Sources/SoapidoApp` | The SwiftUI app. Uses [Sparkle](https://sparkle-project.org) for updates. |
| `CleanerKit/Sources/SoapidoHelper` | A small root helper that only runs `purge`. |
| `CleanerKit/Tests` | Tests. |

Each kind of cleanup is a folder under `CleanerKit/Sources/CleanerKit/Modules` and follows the `Cleaner` protocol. That is the place to start if you want to add one.

## Contributing

Bug reports and pull requests are welcome. For a bug, use **Help > Report a Problem…** in the app: it shows you the whole report before anything is sent. Please add a test for anything that decides what gets deleted.

By sending a pull request you agree that your change can be released as part of Soapido.

Found a security problem? Write to support@soapido.com instead of opening an issue.

## License

[PolyForm Shield 1.0.0](LICENSE), © 2026 Canberk Çakmak. In short:

- You may read, use, change and share the code, at home and at work.
- You may not use it to make a product that competes with Soapido, whether it is sold or free.

The license text is what counts.

The Soapido name and logo are not covered by the license. Please give your version its own name and icon.

Network owner names come from [IPtoASN](https://iptoasn.com) (public domain, PDDL 1.0). Sparkle has its own [MIT license](https://github.com/sparkle-project/Sparkle/blob/2.x/LICENSE).
