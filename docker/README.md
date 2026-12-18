# CS2 server in Docker (PoC)

A proof of concept: the CS2 dedicated server of the game nights running as a container on the mini PC at home instead of an Azure VM created every Monday. Once live it would stay on all the time, restarted every Monday to update CS2; during the PoC it runs only while being tested (`docker compose stop` afterwards, which keeps it stopped across reboots and keeps the install in the volume).

During the PoC the server uses the Azure VM's Game Server Login Token and passwords, so the two must never run at the same time: no tests on a Monday evening. Going live means disabling the Azure pipelines first.

## How it works

- `Dockerfile`: Ubuntu 22.04 with SteamCMD and `screen`, user `steam` (uid 1000). The game is not in the image. A first stage builds our `IxigoPlugin` with the .NET 8 SDK from the build context `plugin_src`: csgo_util's `plugins/IxigoPlugin` on GitHub (`main`) by default, or a local folder set in `IXIGO_PLUGIN_SOURCE`. Like the Azure VM, it tries the newest `CounterStrikeSharp.API` package and otherwise keeps the version the project pins: since 1.0.381 the package needs .NET 10, so today it builds on 1.0.228 (the build log says which), and that build loads fine in CounterStrikeSharp 1.0.381 (tested on 2026-12-18). The image also has `libicu70`: the .NET runtime bundled with CounterStrikeSharp stops the whole server, not only the plugin, when ICU is missing.
- `entrypoint.sh`: at every start it installs or updates CS2 (app 730, anonymous login) into the volume `cs2-install`; installs the newest Metamod 2.0 (from AlliedModders' "latest build" address) and CounterStrikeSharp with its .NET runtime (newest GitHub release), plus the plugin from the image, keeping the installed ones when a download fails; adds Metamod's line to `gameinfo.gi` when a CS2 update removed it; applies the game night settings (`mp_defuser_allocation 2`, `mp_free_armor 2`, `mp_maxrounds 15`, as on the VM); then runs the server inside the `screen` session `cs2` with the console copied to the container's log. Restarting the container therefore also updates CS2 and its add-ons.
- `compose.yml`: the service `cs2` (container `cs2-server`), restarted by Docker when it stops, with ports 27015/udp (game), 27015/tcp (RCON) and 27020/udp (SourceTV), and a capped log.
- `compose.windows.yml`: an override for Docker Desktop on a Windows PC, putting the install in a folder of a Windows drive (`CS2_INSTALL_FOLDER`, by default `E:/ixigo-local/cs2-install`) when Docker Desktop's own disk has no room.
- `.env` (from `.env.example`, never committed): the Game Server Login Token, the two passwords and the optional settings above. Without a token the server runs for the LAN only (`sv_lan 1`); a password left empty is not set, and an RCON password equal to the join password is refused, and so is a password holding a quote, a semicolon or a line break. The entrypoint writes the two passwords into `game/csgo/cfg/ixigo_passwords.cfg`, readable by its owner only, and the command line only says `+exec ixigo_passwords.cfg`: whatever is on the command line shows in every process listing and in CounterStrikeSharp's log, which prints the whole command line at start. The file is read once at start, so `rcon_password` is set only once (CS2 closes every RCON connection when it is set again). The token is still on the command line, so the container's log masks it.

The install takes about 71 GB in Docker's data folder (or the folder of `compose.windows.yml`).

## What RCON does on CS2

Measured on this container on 2026-12-18 (CS2 1.42.0.2) by the csgo_util session preparing rcon-api's new client: the login gets one packet only (no empty packet before it; a wrong password gets id -1, and about five wrong logins ban the address until a restart); every answer is one packet whatever its length (`cvarlist` about 360 KB); an empty terminator packet is answered once; a connection survives `changelevel`. Steam Condenser 1.3.9, rcon-api's library until now, waits for a second login packet and so cannot work on CS2.

## Run it on the mini PC

Copy this folder to `~/cs2-server` on the mini PC, create `.env` from `.env.example`, then:

```bash
cd ~/cs2-server
docker compose up -d --build     # the first start downloads CS2, several minutes
docker logs -f cs2-server        # the console
docker exec -it cs2-server screen -r cs2    # type in the console; Ctrl+A then D to leave it running
docker compose restart           # restart, which also updates CS2
```

Join from a PC on the LAN with `connect 192.168.1.24:27015` in the game's console (and `password <join password>` first when one is set).

On a Windows PC with Docker Desktop, from this folder: `docker compose -f compose.yml -f compose.windows.yml up -d --build`.

`docker exec cs2-server screen -S cs2 -p 0 -X stuff "css_plugins list^M"` lists the loaded plugins in the console.

## Plan

1. CS2 in the container, LAN only (this folder).
2. Metamod, CounterStrikeSharp and our `IxigoPlugin` from csgo_util: `event.txt` written and `ixigo_move` working. Done on 2026-12-18: the plugin loads, writes the events, and `ixigo_move` sent over RCON moved a player.
3. server-helper beside it (events, demo uploads, console commands from the UI), sharing the `screen` session until csgo_util's services use RCON again.
4. The game port forwarded on the router (UDP 27015 only, never TCP 27015), the Game Server Login Token in `.env`, a match with friends from outside, CPU and temperature measured.
5. Going live: the Azure pipelines disabled, the container left on with a restart every Monday before the game night.
