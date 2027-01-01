# CS2 server in Docker

The CS2 dedicated server of the game nights, running as a container on the mini PC at home (192.168.1.24) from 2026-12-21, instead of an Azure VM created every Monday. It stays on all the time and restarts every Monday afternoon to update CS2. server-helper runs inside the same container, as it did beside the game on the VM, so the IxiGo services see no difference: events, demo uploads, console commands from the UI and the Discord bot, team balancing and the DynDNS name `ixigo.selfip.net` all work as before.

The Azure VM path (`Scripts/jenkins/`, the pipelines repo) stays as a manual fallback. The two must never run at the same time: they would share the DynDNS name, register two server-helpers in Eureka, and (with the same Game Server Login Token) clash at Steam. Stop this container first (`docker compose stop`), then run the deploy pipeline by hand.

## How it works

- `Dockerfile`: Ubuntu 22.04 with SteamCMD and `screen`, user `steam` (uid 1000). The game is not in the image.
  - A first stage builds our `IxigoPlugin` with the .NET 8 SDK from the build context `plugin_src`: csgo_util's `plugins/IxigoPlugin` on GitHub (`main`) by default, or a local folder set in `IXIGO_PLUGIN_SOURCE`. Like the Azure VM, it tries the newest `CounterStrikeSharp.API` package and otherwise keeps the version the project pins: since 1.0.381 the package needs .NET 10, so today it builds on 1.0.228 (the build log says which), and that build loads fine in CounterStrikeSharp 1.0.381 (tested on 2026-12-18).
  - server-helper's jar and its Java runtime are copied from the image csgo_util's CI pushes (`SERVER_HELPER_IMAGE`, by default `docker-registry.marco.selfip.net/ixigo/server-helper:latest`), so building needs a login to that registry, which the mini PC has.
  - `libicu70`: the .NET runtime bundled with CounterStrikeSharp stops the whole server, not only the plugin, when ICU is missing.
- `entrypoint.sh`, at every start, in the order of the VM's boot script:
  1. moves the demos of past days from `game/csgo/replays` to `replays-archive` in the volume (server-helper remembers what it uploaded only until it restarts, and they were uploaded by then), and resets `event.txt`;
  2. starts server-helper in the background when `.env` has the Config Server and Eureka addresses (restarted after 30 seconds if it stops; its output goes to the container's log with the prefix `[server-helper]`);
  3. sends the event `start_installing_csgo`, installs or updates CS2 (app 730, anonymous login) into the volume `cs2-install`, installs the newest Metamod 2.0 and CounterStrikeSharp with its .NET runtime plus the plugin from the image (keeping the installed ones when a download fails), then the Quake sounds and the vote's pictures unless the server fell with them (below), makes the map group of the vote, and adds Metamod's line to `gameinfo.gi` when a CS2 update removed it;
  4. applies the game night settings (`mp_defuser_allocation 2`, `mp_free_armor 2`, `mp_maxrounds 15`, as on the VM) and writes the passwords (below);
  5. sends `start_csgo` (on a Monday the Discord bot then announces the server) and asks dem-manager to retry the demos it failed to parse;
  6. runs the server inside the `screen` session `cs2`, the console server-helper types into, with the console copied to the container's log.

  When the server ends, the script ends too and Docker starts the container again; before that it notes whether somebody asked for it (`docker stop`, `docker restart`) or the server fell.

  Restarting the container therefore also updates CS2 and its add-ons. Events and calls go through the IxiGo gateway on the LAN (`IXIGO_GATEWAY_URL`), each signed with the keys of `IXIGO_SECURITY_KEYS` (csgo_util, `docs/security.md`); a failed call never stops the server.
- Passwords: the entrypoint writes the join and RCON passwords into `game/csgo/cfg/ixigo_passwords.cfg`, readable by its owner only, and the command line only says `+exec ixigo_passwords.cfg`, because whatever is on the command line shows in every process listing and in CounterStrikeSharp's log, which prints the whole command line at start. The file is read once at start, so `rcon_password` is set only once (CS2 closes every RCON connection when it is set again). A password left empty is not set, an RCON password equal to the join password is refused, and so is a password holding a quote, a semicolon or a line break. The token is still on the command line, so the container's log masks it.
- `compose.yml`:
  - the service `cs2` (container `cs2-server`), restarted by Docker when it stops, with ports 27015/udp (game), 27015/tcp (RCON, LAN only), 27020/udp (SourceTV) and server-helper on `SERVER_HELPER_PORT` (8089 by default, since 8084 is taken on the mini PC; server-helper listens on 8084 inside and registers the published port in Eureka). It gets twice the CPU share of other containers, for when dem-manager parses demos during a match;
  - the service `scheduler` (container `cs2-scheduler`, profile `live`, so only where `.env` has `COMPOSE_PROFILES=live`): BusyBox's crond with the Docker socket, running the weekly jobs on Italian time. Monday 17:30: `docker restart cs2-server` (the update, and the Discord bot's announcement). Tuesday 04:00: the `shutdown` event, sent from the game's container, which has the keys to sign it (`docker exec cs2-server /home/steam/entrypoint.sh event shutdown`), after which server-helper uploads the last Monday demos, the newest one included (it skips the newest otherwise, as the server may still be writing it). The jobs' output is in `docker logs cs2-scheduler`.
- `compose.windows.yml`: an override for Docker Desktop on a Windows PC, putting the install in a folder of a Windows drive (`CS2_INSTALL_FOLDER`, by default `E:/ixigo-local/cs2-install`) when Docker Desktop's own disk has no room. Leave server-helper's settings and `COMPOSE_PROFILES` out of that `.env`: a second server-helper would register in Eureka beside the live one.
- `.env` (never committed): written by `Set-ServerEnv.ps1`, see below; `.env.example` lists every setting.

- `quake-sounds/`: the settings of the Quake sounds and of the Workshop items the players get; `map-group.py`: the map group of the vote; `test/`: the tests of both, run in the image (the command is at the top of each).

The install takes about 71 GB in Docker's data folder (or the folder of `compose.windows.yml`).

## The Quake sounds

"First Blood", "Headshot", "Godlike", as in the CSGO days (csgo_util, iteration 24, ADR-012). CS2 plays only sounds that are on the player's own PC, so two add-ons share the work:

- [MultiAddonManager](https://github.com/Source2ZE/MultiAddonManager), for Metamod, has every player's game download the pack of sounds, the Workshop item 3461824328 (8 MB, once), when they join. The newest release is installed at every start, like Metamod's own.
- [cs2-quake-sounds](https://github.com/Kandru/cs2-quake-sounds), for CounterStrikeSharp, says which sound plays when. The image has a fixed release of it, checked by its SHA-256.

No sound file is in this repository or in the image. `quake-sounds/QuakeSounds.json` says what plays when: change it there and build the image again, because every start puts it over the server's own copy (`game/csgo/addons/counterstrikesharp/configs/plugins/QuakeSounds/QuakeSounds.json`). Only its `data` part is taken from the server: the plugin saves there who turned the sounds off with `!qs`.

What is not plain from that file:

- **The sounds are named as files** (`sounds/cs2/quakesounds/...vsnd`), not as the pack's sound events: those are heard only near the killer, and tell where the killer is. Files play for everybody at full volume, and `_volume` has no effect on them.
- **The count of kills starts again at each round** (`reset_kills_on_round_start`). With `false` it goes on until the player dies, but First Blood is then heard once a map.
- **One sound a kill:** a streak's first, then the special ones (First Blood, the knife, a headshot), then a weapon's. A teammate killed by somebody whose count stands on a streak repeats the streak's sound instead of Teamkiller: rare, and the plugin's own rule.
- **The pack's Last Man Standing is left out on purpose:** the plugin plays it to the team of the last one alive in place of the kill's own sound, so everybody else hears nothing for that kill, and with three a side that is nearly half of them.
- **`selfkill` names a file that does not exist,** so that a suicide is silent: without that line the plugin announces it as a teamkill.
- The bomb's countdown of the pack is left out on purpose: it would tell everybody the exact second.

**When they bring the server down.** MultiAddonManager has to be built again for most CS2 updates, usually within a day, and until then it can crash the server as it starts. The entrypoint therefore leaves both add-ons out of the next start when the server fell within five minutes of a start, or for the second time in six hours, with the sounds on. The second rule is for an add-on that fails when the first player joins, which can be hours after the start: an empty server sleeps. It says so in the container's log and, on a Monday, on Telegram. They come back with the next restart somebody asks for, the weekly one included, and with one of the mini PC or of Docker itself. It cannot tell why the server fell: a fall of CS2 itself counts, and so does `quit` typed in its console. What it remembers is in the file `quake-sounds-state` of the volume. To bring them back at once: `docker restart cs2-server`. To turn them off for good: `QUAKE_SOUNDS=off` in `.env`, then `docker compose up -d`. That is also the way out when they do harm without the server falling, which this guard cannot see: a server that hangs, or players who cannot join.

Never change `sv_lan` on a running server: CS2 falls at the next change of map, with or without add-ons (2026-12-31).

## The vote for the next map

At the end of a match the game's own "Vote for the next map" offers ten of our maps, those of the site's CS2 server page, in rotation (csgo_util, iteration 25, ADR-013). Three pieces:

- **The map group.** At every start `map-group.py` makes `game/csgo/gamemodes_server.txt`, with the group `mg_ixigo`, from the `maps.json` that IxigoPlugin brings, and the server starts with `+mapgroup mg_ixigo`. Without a good list it starts with Valve's group, and says so in the log. The maps are never changed here: csgo_util's `tools/maps` writes the list, and building the image again brings it.
- **The plugin** chooses the ten and loads a Workshop map that won. What was offered and played is in `game/csgo/addons/counterstrikesharp/configs/plugins/IxigoPlugin/map-rotation.json`. The log has `Map vote:` with the ten maps, then the winner.
- **The pictures on the tiles** are our Workshop item 3868202616 (3.3 MB, unlisted). MultiAddonManager has each player's game download it: the game asks them once. It is in `mm_client_extra_addons`, for the players alone, so the server does not need it and the demos do not name it.

The vote does not need the pictures: with `QUAKE_SOUNDS=off`, or when MultiAddonManager was left out after a fall, the tiles have their names only.

**A Workshop item that cannot be had.** When the server cannot download an item of `mm_extra_addons`, MultiAddonManager loads the map again, and on a Workshop map it does so without end, every two seconds (2027-01-01, with an item Steam had not approved yet). So at every start `quake-sounds/packs.py` leaves out an item that is neither on the server nor to be had, and one for the players alone that is not to be had, with a warning in the log. It has SteamCMD download the item as a stranger, which takes some 15 seconds: Steam's public item details say "not found" of an unlisted item, as of one that is not there. Steam's moderators approve each new item and each new version of one; until then only its owner gets it.

## Settings: Set-ServerEnv.ps1

Run on a Windows PC with SSH access to the mini PC (key login), from this folder:

```powershell
.\Set-ServerEnv.ps1                 # mini PC 192.168.1.24, user marco, folder ~/ixi_go/docker
.\Set-ServerEnv.ps1 -DryRun         # asks everything, shows the result with secrets hidden, writes nothing
```

It reads the current `.env` and the IxiGo stack's `~/ixigo/.env` over SSH, then asks for each setting: Enter keeps the value offered (the current one, else the one copied from the stack, else the default), a new value replaces it, `-` empties it. Secrets are typed hidden and never printed. You type only the Game Server Login Token and the join password; the RCON password, the Config Server and Eureka settings, the keys our services sign their calls with and the mini PC's address come from the stack's `.env`. The file is written through SSH's standard input, readable by its owner only, and the script offers to restart the server with it (`docker compose up -d`, which disconnects every player).

The RCON password must be the one the IxiGo services log in with, from `~/ixigo/.env`: run the script again whenever that one changes, and the same for `IXIGO_SECURITY_KEYS`, `IXIGO_SECURITY_MODE` and `IXIGO_EUREKA_SERVER`.

## Run it on the mini PC

The first time:

```bash
git clone https://github.com/marcosolina/ixi_go.git ~/ixi_go
# then, from a Windows PC: .\Set-ServerEnv.ps1 (answer y to start it), or on the mini PC:
cd ~/ixi_go/docker && docker compose up -d --build     # the first start downloads CS2, several minutes
```

Every day use, in `~/ixi_go/docker`:

```bash
docker logs -f cs2-server                     # the console and server-helper
docker exec -it cs2-server screen -r cs2      # type in the console; Ctrl+A then D to leave it running
docker restart cs2-server                     # restart, which also updates CS2 and its add-ons
docker logs cs2-scheduler                     # the weekly jobs
docker compose stop                           # stop everything (stays stopped across reboots)
git pull && docker compose up -d --build      # a new version of this folder, the plugin or server-helper
```

The weekly restart updates CS2, Metamod and CounterStrikeSharp, not the image: a change to the plugin or to server-helper in csgo_util reaches this server only with `docker compose up -d --build`.

`docker exec cs2-server screen -S cs2 -p 0 -X stuff "css_plugins list^M"` lists the loaded plugins in the console.

Players connect with `connect ixigo.selfip.net` (after `password <join password>`); from the LAN, `connect 192.168.1.24:27015`. On the router only UDP 27015 is forwarded to the mini PC (and UDP 27020 if anyone watches through SourceTV); never TCP 27015 (RCON) or server-helper's port.

## What RCON does on CS2

Measured on this container on 2026-12-18 (CS2 1.42.0.2) by the csgo_util session preparing rcon-api's new client: the login gets one packet only (no empty packet before it; a wrong password gets id -1, and about five wrong logins ban the address until a restart); every answer is one packet whatever its length (`cvarlist` about 360 KB); an empty terminator packet is answered once; a connection survives `changelevel`. Steam Condenser 1.3.9, rcon-api's library until now, waits for a second login packet and so cannot work on CS2.

## History

1. CS2 in the container, LAN only (2026-12-18).
2. Metamod, CounterStrikeSharp and our `IxigoPlugin`: the plugin loads, writes the events, and `ixigo_move` sent over RCON moved a player (2026-12-18).
3. server-helper inside the container: registered in Eureka, console commands from the gateway reach the game, the `shutdown` event uploads demos, DynDNS points `ixigo.selfip.net` at home (2026-12-18).
4. The Game Server Login Token set (VAC secure, logged on to Steam) and UDP 27015 forwarded on the router (2026-12-18).
5. Live from the game night of 2026-12-21, with the Azure schedules turned off.
