# Heroes Renewed

A native port of Medal of Honor: Heroes 1 & 2 (PSP), rebuilt in Godot 3, for PC (Windows), Mac, Linux, PS Vita, Switch, Android and iOS, with a dedicated server for community servers.

This contains **no files of the original games**. To play, you need your own copies of both games as `.iso` files:

- Medal of Honor: Heroes, US, ULUS-10141
- Medal of Honor: Heroes 2, US, ULUS-10310

The installer checks both discs, then makes the game from them on your computer. With only one of them it does not build, because the maps, weapons and menus of the two games are used together.

| | |
|---|---|
| ![The campaign menu](screenshots/1.png) | ![Skirmish setup](screenshots/2.png) |
| ![The server list](screenshots/3.png) | ![A deathmatch scoreboard](screenshots/4.png) |

## The easy way

Take the download for your computer, unpack it and start it.

- **Windows** (64-bit): extract the whole zip, then double-click `Start Installer.cmd`. The same zip also works in [RecompLauncher](https://recomplauncher.com).
- **Linux** (64-bit PC with a desktop): unpack, double-click `Heroes Renewed Installer` (allow it if asked), or run `./start-installer.sh`.
- **Mac** (Apple silicon only): unpack, double-click `Heroes Renewed Installer`. macOS refuses the first time: open System Settings, Privacy & Security, and press *Open Anyway*. If Rosetta or sound libraries are missing, the window offers to install them.
  If macOS says Python 3.13 was prevented from making changes (or the build stops with *Operation not permitted*), allow it from that notification, or in System Settings, Privacy & Security, App Management, and press **Build** again.

The window shows what it will download and how much room it needs before it starts. When it is done, the **Build** button becomes **Play**, which starts the game for your computer and **Show the game files** opens the builds for other devices. **Remove what the launcher added** deletes the downloaded tools and working files; your game stays.

**Android:** a newer build installs over the one you have and your progress stays, as long as it is made on the same computer. The key that signs it is in `HeroesRenewedKeys` (in `%LOCALAPPDATA%` on Windows, `~/Library/Application Support` on a Mac, `~/.local/share` on Linux): keep that folder. A game installed from a 0.1.0 build may have to be uninstalled once, which removes its saves, because 0.1.0 threw its key away.

**Keyboard:** movement and lean go by where the keys are, so an AZERTY keyboard plays on ZQSD with A and E to lean.

## iPhone and iPad

Only on a Mac, with Xcode from the App Store opened once. You get two things in `builds/ios`:

- an `.ipa` without a signature, for a sideloading program such as Sideloadly or AltStore and your own Apple ID;
- the Xcode project: open it, choose your team under *Signing & Capabilities*, give the app a bundle name of your own, press Run.

With a free Apple ID an app must be installed again every 7 days: that is Apple's rule.

## From the source

Python 3.11 or newer with `numpy` and `pillow` (and Tk for the window; on Linux and Mac use a virtual environment):

    python -m pip install numpy pillow
    python installer/window.py

Without a window:

    python installer/build.py HEROES.iso HEROES2.iso --targets windows,linux,macos,vita,switch,server

(`ios` can be added on a Mac.) A Windows game made on Linux or a Mac works the same but has the engine's icon.

Please do not share the finished game: it contains the original's files. Share this installer instead.

## Credits

- [Godot Engine](https://godotengine.org) 3.5.3, by Juan Linietsky, Ariel Manzur and the Godot contributors.
- [Homebrodot](https://github.com/Homebrodot/Godot), the port of Godot 3 to PS Vita and Switch that those versions run on.

## Licence

Our own code: [MIT](LICENSE). Exceptions, with their licences beside them: `platform/vita/runtime` (Godot and Homebrodot), `assets/touch` (Kenney, CC0; button icons from [SVG Repo](https://www.svgrepo.com), and "Punch blast" by Lorc from [game-icons.net](https://game-icons.net) under CC BY 3.0; see `assets/touch/ICON_CREDITS.txt`), the Cinzel font and the word set in it (`installer/own`, SIL Open Font License). The licence does not cover the original games or anything made from their discs.

Not made, supported or approved by Electronic Arts. Medal of Honor is a trademark of Electronic Arts.
