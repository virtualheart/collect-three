# Collect 3

A fast multiplayer movie-paper set-collection party game for **3–8 players**, built with **Godot 4.7**.

Trade movie papers, shout **SET** — then race to touch the winning hand!

![Collect 3 screenshot](screenshot.png)

## Play

- **Android:** install `build/collect-three.apk`.
- **From source:** open the project with Godot 4.7 and run `lobby.tscn`.

## Features

- Online multiplayer over ENet (create room, join by address, find nearby rooms)
- Offline table vs bots
- Touch and mouse support

## Project layout

| Path | Purpose |
|------|---------|
| `lobby.tscn` / `lobby.gd` | Main menu and multiplayer lobby |
| `game.tscn` / `game.gd` | Gameplay |
| `net/` | Networking services |
| `audio/`, `ui/`, `icon/` | Assets |
| `build/` | Exported Android APK |
