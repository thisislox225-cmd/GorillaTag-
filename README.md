# Gorilla Tag Map VR (Godot 4.3+)

Your map, your gorilla rig, the original Gorilla Tag locomotion, and online infection-style tag.

**This project was written without being able to run Godot, so it has never been executed.**
Expect to fix a few small errors on first run. The Output panel will point at the line.

## Open it
1. Install Godot **4.3 or newer** (standard build, not .NET).
2. Open `project.godot`. Let it import the assets (the map is large, so the first import takes a minute).
3. **Project Settings > XR > OpenXR**: click the *Open Action Map* tab once so Godot creates `openxr_action_map.tres`. Without it the controllers won't track.
4. Press F5. With a headset connected (SteamVR / Meta Link / any OpenXR runtime) it starts in VR. With no headset it starts in desktop mode (WASD, mouse, Space) for quick testing.

## Playing online
Edit `scripts/config.gd`:
- `DEFAULT_MODE = "host"`: this machine hosts and plays.
- `DEFAULT_MODE = "join"` + `DEFAULT_ADDRESS = "<host ip>"`: join someone's game. Open **UDP 7777** on the host.
- Dedicated server (no VR): `godot --headless --path . -- --server`. Command-line flags `--host` and `--join=IP` also work.

A round needs `MIN_PLAYERS` (2) players. One random player starts infected (lava skin and faster launches). Touch a survivor with your hands or head to infect them. The round ends when everyone is infected or the 120 s timer runs out.

## What's from where
- **Locomotion**: a port of `Player.cs` from your GorillaLocomotion package, with its values (8-frame velocity average, 1.5 m arms, 6.5 m/s cap, 1.1x multiplier, hand/head sphere-casts, unstick). Infected players launch faster (8.5 m/s, 1.3x), taken from the Roblox model's round config.
- **Avatar**: `gorilla_rig.glb`. The head follows the headset and each arm is two-bone IK to the controller. The gorilla skins are applied to the fur as triplanar textures, because the skin meshes in `gorillas.glb` have different topology from the rig. Lava is the infected skin.
- **Map**: `GorillaTagMap.glb` (converted from your FBX, 27 textures missing from the original zip so those materials are flat colours). Collision is built at runtime; foliage (`leaves`, `bush` materials) has none.

## Likely things to tune
`scripts/avatar.gd`: `AVATAR_SCALE`, `ELBOW_POLE` (elbow direction), `LOCAL_BACK_OFFSET`, `FACING_FIX` (flip to 0 if the gorilla faces backwards), `SKIN_TILE`.
`scripts/config.gd`: `SPAWN_CENTER`, all locomotion and round numbers.

## Not done
Finger animation, hand rotation, voice chat, lobbies/room codes, Quest standalone export (needs the Godot OpenXR Vendors plugin and the Android build template), cosmetics/shop, other maps' game modes.


---

# Online features: PlayFab, room codes, public lobby, cosmetics, owner room, guns

**Status: written but never run in Godot. Expect small first-run errors.**

## PlayFab setup
- Title ID is set in `scripts/config.gd` (`PLAYFAB_TITLE_ID`, currently `16C709`). The Title ID is safe to ship.
- **Never put your PlayFab secret key in the project.** The game server reads it from the `PLAYFAB_SECRET_KEY` environment variable only.
- Enable "Allow client to post player statistics" is not needed. Client login uses `LoginWithCustomID` (create accounts enabled).

## Roles
Set **read-only** player data (Game Manager > Players > Internal/Read-only data) on your account:
`role` = `owner` (or `mod`). Clients cannot write this key, and the server re-checks it on every join.

## Cosmetics
- Catalog: `data/cosmetics.json` (4 sample items; replace with your Canopy Tag items).
- Item fields: `id, name, slot (head|face|back|hand_l|hand_r), free, owner_only, asset?, parts[]`.
- Ownership: read-only player data key `cosmetics` = CSV of item ids (e.g. `sample_cape,sample_halo`), or PlayFab inventory ItemIds. Owners own everything (`OWNER_OWNS_ALL`).
- Equipped items are saved in user data key `equipped`.

## Rooms
- Menu: Quick play, Join by code, Public rooms, Create public / private / owner room, Cosmetics.
- Codes are 4 letters. Hosting registers a PlayFab Lobby and tries UPnP on UDP 7777. If your router refuses UPnP, forward UDP 7777 manually, or set `PUBLIC_IP_OVERRIDE`.
- Always-on public servers: add Title Data key `public_servers` = `[{"name":"Main","address":"1.2.3.4","port":7777}]`.
- **Owner room** needs a server that can verify players, i.e. one with `PLAYFAB_SECRET_KEY` set.

## Dedicated server
```
PLAYFAB_SECRET_KEY=xxxx godot --headless -- --server --room=owner --code=ABCD
```
`--room=public|private|owner`. An owner room exits at startup if the secret key is missing.

## Guns (owner room, owner role only)
Kill gun and ban gun (the "band gun" was read as "ban gun"). All hits and bans are decided on the server. Bans go through PlayFab `BanUsers` plus a local `user://bans.json`, and are logged to `user://admin_log.txt`.
- VR: left menu button = menu, left X = cycle gun mode, right trigger = fire (hold about 1 s to ban).
- PC: Tab = menu, Q = cycle, left mouse = fire.

## Not done
The Canopy Tag cosmetics could not be imported, because the shared chat link cannot be read from here. Paste the cosmetic definitions or attach the files and they can be converted into `data/cosmetics.json`.


---

# GorillaTag? (horror edition)
The game is now a horror game called **GorillaTag?**: a dark foggy night, a weak cold moon, a flashlight for survivors, infected players with glowing red eyes, a low drone, a heartbeat that speeds up when a monster is near, a stinger when you get infected, rare moon flicker, and distant noises. Tune it in `scripts/game.gd` (fog, ambient, moon) and `scripts/horror.gd`. The audio is generated and lives in `assets/audio/`; replace the files with your own if you like.

## Building for Quest (GitHub Actions)
1. Put this project in a GitHub repo and push to `main`.
2. Actions > "Build Quest APK" > download the `GorillaTag-quest-apk` artifact.
3. `adb install -r GorillaTag.apk` (developer mode on the headset).
The workflow (`.github/workflows/build-quest.yml`) installs the Godot OpenXR Vendors plugin, the Android Gradle template and a debug keystore, then exports the `Quest` preset from `export_presets.cfg`. This was written without being able to run it, so the first build may need a tweak. If the plugin step fails, set `VENDORS_TAG` to a release tag from the godot_openxr_vendors repo. It makes a debug-signed APK for sideloading, not a Store build.

Note: the export preset lives in `ci/export_presets.cfg` (the workflow copies it to the project root), and the Quest build needs Godot 4.4 or later.
