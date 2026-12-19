<div align="center">

<img src="Icon/AppIcon-preview.png" width="128" alt="RocketBar icon" />

# 🚀 RocketBar

**Turn your MacBook Touch Bar into a neon playground.**
Live themes, rocket transitions, a full control strip, two mini-games and a pet cat — all drawn at 60 fps.

![platform](https://img.shields.io/badge/macOS-Touch%20Bar%20MacBooks-blueviolet) ![swift](https://img.shields.io/badge/Swift-single%20file-orange) ![license](https://img.shields.io/badge/license-MIT-green)

</div>

## ✨ Features

- **9 animated themes** — Cute Cat, Aquarium, Night Sky, Rainbow, Fireflies, Aurora, Deep Space, Sunset and a **Neon Equalizer that dances to your Mac's audio**.
- **Rocket menu** — tap 🚀 to expand the menu; switching themes launches a rocket with a smoke trail that reveals the new scene behind it.
- **Control mode** — a neon recreation of the Touch Bar (brightness, volume, media, lock…) with the native macOS on-screen HUD.
- **🏃 Cat Runner** and **☄️ Meteor Dodge** games, plus a **🐾 Tamagotchi cat** that keeps living while the app is closed.
- **Auto-launch at login**, menu-bar controls, and a styled installer.

## 📦 Install

Download `RocketBar-Installer.dmg` from [Releases](../../releases), open it and click **Pasang RocketBar**.
(The app is ad-hoc signed — if Gatekeeper complains, right-click → Open.)

## 🛠 Build from source

Needs only the Xcode Command Line Tools (Swift).

```bash
./build.sh            # builds "RocketBar by Himawan.app"
./build-installer.sh  # builds the installer + DMG into dist/
```

All app code lives in [`main.swift`](main.swift); the installer in [`Installer/`](Installer); the icon generator in [`Icon/`](Icon).

## ⚠️ Notes

Uses private macOS APIs (DFRFoundation for the Touch Bar, OSD for the volume HUD) — fine for personal use, not App Store material. System-audio capture for the equalizer asks for permission the first time.

---

<div align="center">© Himawan, end of 2026</div>
