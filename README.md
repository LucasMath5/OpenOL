# OpenOL Relay

<p align="center">
  <a href="./README.md">🇺🇸 English</a> /
  <a href="./README_RU.md">🇷🇺 Русский</a>
</p>

<img src="./docs/assets/OpenOL.webp" width="100%">

TUI/GUI - Relay between [OpenOL](https://github.com/ShyKiss/OpenOL) clients — a modded client for the game Outlast.

Relay is the UDP server of an OpenOL game. It decides what happens to the shared world (doors, triggers, checkpoints), checks what players report, and sends the result to everyone in the room. It doesn't run the game engine: enemy AI runs on one of the players or in a separate headless simulator, chosen by the relay.

To build it, see [docs/BUILD.md](./docs/BUILD.md). To run it in a container, see [docs/HOSTING.md](./docs/HOSTING.md).

## Features

- **UDP server** for 128 clients and up to 64 rooms
- **Encrypted traffic**, and a server key that clients remember so nobody can impersonate the server
- **Rooms** with or without a password. Passwords aren't sent over the network, and only their hashes are stored
- **Bans** — global and per-room, with a reason
- **World sync** for players who join later: player, door, enemy and pickup states
- **Door priority per player** — while one player is interacting with a door, the others get a denial (`DOOR_DENY`)
- **Settings storage** in `relay.db` (JSON) next to the executable
- **Two interface types**: TUI (console with a scrolling log and an input line) and a GUI built on ImGui
- **Packet rate limiting** and automatic timeout of inactive clients

### Shared checkpoints (Duo preview)

When either player reaches a new checkpoint after reaching the room's current checkpoint, it becomes the recovery point for both players. A player catching up cannot replace it with an older checkpoint or a checkpoint the other player previously skipped. Rejoining or respawning at a different checkpoint within the map redirects only that player to the shared one. Players already moving through the map keep playing normally.

The relay retains checkpoints for the current world while the room is active. Changing maps or explicitly restarting a solo room starts a new checkpoint history. The existing 2.2.0 client's session messages support this behaviour without a client rebuild.

### Proximity voice (Duo preview)

The Windows `OpenOL_Duo_Voice` companion uses the relay's existing encrypted UDP transport through the private Duo tunnel, without injecting code into Outlast. The standalone relay accepts up to two voice companions only when bound to `127.0.0.1` and started with `OPENOL_DUO_VOICE=1`. Voice companions link to the unique game nickname in the same room; they do not count as players.

The companion measures ambient noise and normal speech locally. Voice activates automatically above the calculated threshold. Press T in the voice window to enter a threshold from -90 to -1 dBFS or A to restore automatic sensitivity. F8 toggles mute. The profile stores the device name, measured levels and threshold, and can import the old four-stage calibration. The relay applies distance falloff and left/right direction to 16 kHz mono audio using recent game positions and yaw. Initial radii are 200/800/1500/2500 world units. Players in another map, loading, out of range or without fresh positions receive no voice frames. Enemy-authority noise events contain the intensity, location and radius, but the original 2.2.0 client does not act on the event. The experimental client hearing integration requires rebuilding and playtesting OpenOL.

## Configuration

All settings are stored in the `relay.db` file (JSON format), which is created next to the executable. Rooms, password hashes and bans are kept there as well:

```json
{
  "config": {
    "name": "OLServer",
    "ip": "0.0.0.0",
    "port": "7777"
  },
  "rooms": [
    {
      "code": "PUBLIC",
      "password": "",
      "trusted": [],
      "bans": []
    }
  ],
  "bans": []
}
```

The file is rewritten when settings are changed through commands/GUI and on server shutdown. The `trusted` list is no longer used.

The server key is stored separately in `relay.db.key`. Keep this file: see [docs/HOSTING.md](./docs/HOSTING.md).

## Commands

Available both in the TUI and in the input field on the **Log** tab in the GUI.

| Command | Description |
| --- | --- |
| `list` | List players per room |
| `rooms` | List active rooms |
| `kick <id>` | Kick a player |
| `ban <id> [reason]` | Global ban by the player's IP |
| `ban room <code> <id> [reason]` | Ban a player in a specific room |
| `unban <ip>` | Remove a global ban |
| `unban room <code> <ip>` | Remove a ban in a room |
| `bans` | List all bans |
| `room create <code> [password]` | Create a room |
| `setpw <code> <password>` | Change a room's password |
| `stats` | Server key, traffic, refused joins, and each player's connection |
| `log on\|off` | Toggle packet logging |
| `quit` | Shut down the server |

## Built with

| Project | Purpose |
| --- | --- |
| [OpenOL](https://github.com/ShyKiss/OpenOL) | The modded Outlast client this Relay is made for |
| [Dear ImGui](https://github.com/ocornut/imgui) | Graphical interface (GUI build) |
| [SDL2](https://github.com/libsdl-org/SDL) | Window and input for the GUI build on Linux/macOS |
| [Monocypher](https://monocypher.org) | Encryption and password hashing |
