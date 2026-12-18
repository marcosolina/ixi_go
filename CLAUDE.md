# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working in this repository.

## What this is

`ixi_go` holds the scripts that turn a blank Ubuntu VM in Azure into the CS2 dedicated server for Marco's weekly game night with friends (Mondays). It is one piece of a larger personal project (IxiGo) spread over several repos, and nothing in here builds or deploys by itself: an Azure pipeline creates the VM, a Jenkins job copies these scripts onto it, and the scripts install and start CS2 plus the IxiGo pieces that must run beside the game server.

This is a personal project: write docs, comments and commit messages in English.

**This repo is public on GitHub, and so is this file.** Keep account and organisation names, secrets, internal hostnames beyond those the scripts already use, and security weaknesses out of every file here. Those notes live in the private pipelines repo's `CLAUDE.md` (`E:\Workspaces\Azure\pipelines\CLAUDE.md`): read it before changing the VM's setup, its secrets or the Jenkins handoff, and before running a pipeline.

| Piece | Local clone | Remote | Role |
| --- | --- | --- | --- |
| `ixi_go` (this repo) | `E:\Workspaces\Git\ixi_go` | `github.com/marcosolina/ixi_go`, branch `main` | What runs on the game server VM: provisioning, the boot script, the plugin build |
| `csgo_util` | `E:\Workspaces\Git\csgo_util` | `github.com/marcosolina/csgo_util`, branch `main` | The IxiGo services (Spring Boot, React UI, demo parsers), the CS2 plugin `IxigoPlugin` and `IxigoServerHelper`. Its own `CLAUDE.md` is detailed: read it for anything about the services |
| `pipelines` | `E:\Workspaces\Azure\pipelines` | private Azure DevOps repo, branch `main` | The Azure pipelines that create the VM before the game night and delete it after. Its `CLAUDE.md` holds the private notes |
| `csgo_props` | `E:\Workspaces\Git\csgo_props` | `github.com/marcosolina/csgo_props`, branch `main` | Runtime configuration of every service, served by the Config Server; server-helper's settings are in `ixigo-server-helper/` and `application-azure.yml` |
| Jenkins job `IxiDeployVm` | not cloned | private backup (see the pipelines `CLAUDE.md`) | The glue between the pipeline and this repo (step 2 below). Jenkins runs in a container on the mini PC |

CS2 is the only game: CSGO can no longer be deployed, and its scripts were removed in December 2026 (they stay in git history). Names that still say "csgo" are not leftovers: `game/csgo` is CS2's own folder, and `STEAM_CSGO_KEY`, `ENV_CSGO_INSTALL_FOLDER`, `IXIGO_CSGO_PASSW`, `CSGO_IP` and the events `start_installing_csgo` and `start_csgo` are contracts with the Jenkins job, server-helper, csgo_props and the event dispatcher, so never rename them here alone.

The map list of the UI's CS2 server page lives in csgo_util (`tools/maps/workshop-maps.json`, `add-map` skill), not in this repo.

## Game night lifecycle

Everything is rebuilt from scratch every week: a new VM, a fresh CS2 install, the plugin and server-helper built from csgo_util `main`, the scripts taken from this repo's `main`. A merge to `main` here or in csgo_util reaches the game server at the next VM creation; nothing is deployed in between. Times are UTC (Azure cron, no daylight saving adjustment).

1. **Monday 16:30, Azure pipeline `deploy-cs2-vm`** (pipelines repo): sends the event `start_deploy_vm`, creates the VM (Ubuntu 22.04, admin user `marco`, OS disk grown to 120 GB), opens ports 27015, 27020, 27005, 51840 and 8084, then starts Jenkins `IxiDeployVm` with the VM's public IP and the secrets the scripts need. The Azure run ends there: it neither waits for Jenkins nor checks its answer. Resource names and the secrets' source are in the pipelines `CLAUDE.md`.
2. **Jenkins `IxiDeployVm`** (about 4 minutes): checks out this repo's `main`, sends `start_configuring_vm`, replaces the `#{TOKEN}#` placeholders of `Scripts/jenkins/cs2.tokenised.sh` with `sed` and saves the result as `cs2.sh`. Then, over SSH as `marco@<ip>` with Jenkins' own key, one of the keys the pipeline installs: copies `cs2.sh` to `/tmp` and `startCs2ServerAzure.sh` plus `installMetaModAndPlugin.sh` to `~/`, strips CR from all three, adds sudoers lines so `marco` can run `shutdown` and `reboot` without a password, runs `sudo /tmp/cs2.sh`, and finally `sudo shutdown -r +1`.
3. **`cs2.tokenised.sh`** (provisioning, once per VM, as root): installs apt packages (JRE, Maven, .NET SDK 8, screen, jq, 32-bit libs), clones csgo_util `main` into `/tmp` and builds server-helper with the root aggregator (`mvn -pl services/IxigoServerHelper -am package`), clones this repo for `Scripts/jars/startHelper.sh`, puts both in `~/cs2/jars`, appends the env vars listed below to `/etc/profile`, writes the VM's public IP as `eureka.instance.ipAddress` into `~/cs2/jars/application.properties`, installs SteamCMD with its `steamclient.so` links, and writes `/etc/rc.local` so every boot starts `~/startCs2ServerAzure.sh` inside a detached `screen` session named `cs2` (logging with `-L`).
4. **Every boot, `startCs2ServerAzure.sh`** (as `marco`, inside screen `cs2`): resets `event.txt` to `NO`, starts server-helper, sends `start_installing_csgo`, installs or updates CS2 with `steamcmd +app_update 730` (so the server always runs the current release), runs `installMetaModAndPlugin.sh`, sends `start_csgo`, asks dem-manager to retry failed demos (`POST .../demmanager/parse/failed`), forces `mp_defuser_allocation 2`, `mp_free_armor 2` and `mp_maxrounds 15` into `gamemode_competitive.cfg`, and starts `game/cs2.sh -dedicated` on port 27015 (competitive, `mg_active`, `de_inferno`, SourceTV with autorecord, GSLT from `ENV_STEAM_CSGO_KEY`, and the join password `+sv_password` from `IXIGO_CSGO_PASSW` when it is not empty; when it is, the script prints a warning in the screen log and the server is open). When the server process exits, crash or `quit` alike, the script runs `sudo reboot now`: the VM restarts and the whole boot sequence runs again.
5. **`installMetaModAndPlugin.sh`**: exits at once if `~/cs2/game/csgo/addons` already exists. Otherwise it adds the `Game csgo/addons/metamod` line to `game/csgo/gameinfo.gi`, downloads the latest CounterStrikeSharp "with-runtime" Linux release (GitHub API) and the latest Metamod dev build (scraped from `sourcemm.net`), clones csgo_util `main`, builds `plugins/IxigoPlugin` with `dotnet build` against the latest `CounterStrikeSharp.API` NuGet package, and copies the whole `addons` tree into `game/csgo`.
6. **During the night**: the plugin writes each game event name to `game/bin/linuxsteamrt64/event.txt`. Server-helper (port 8084, `IXIGO_PROFILE=rasp,azure`) polls that file every second and posts each change to the event dispatcher, uploads new demos from `game/csgo/replays` to dem-manager (only on Mondays: `upload-files-only-if-monday`), types the console commands sent from the UI and the Discord bot into screen `cs2` (`screen -S cs2 -p 0 -X stuff`), and points `ixigo.selfip.net` at the VM's public IP through DynDNS every 10 minutes. Players connect to `ixigo.selfip.net:27015`. To balance the teams (on warmup or `!balance`), the Discord bot posts `ixigo_move <comma separated Steam IDs of the T side>` to server-helper's `/ixigohelper/cs2input`; that console command is the plugin's (`plugins/IxigoPlugin/IxigoPlugin.cs` in csgo_util): it moves those players to T and every other human to CT, then restarts the match in 10 s. The plugin is the only part of the server that writes `event.txt` and the only way to move players, so if Metamod or CounterStrikeSharp fails to load, the game still runs but events stop and balancing does nothing.
7. **Monday 21:30, Azure pipeline `delete-cs2-vm`**: sends `shutdown` (server-helper uploads the newest demos), waits 60 s, sends `start_delete_resources`, then deletes the VM's resource groups.

The event names (`start_deploy_vm`, `start_configuring_vm`, `start_installing_csgo`, `start_csgo`, `start_delete_resources`, `shutdown`) are values of the `EventType` enum in csgo_util (`libs/IxigoEventDispatcherContract`), so a new one needs that enum too. They are posted to `https://marco.selfip.net/ixigoproxy/ixigo-event-dispatcher/eventsdispatcher/event`, and the dispatcher forwards them to its listeners (Discord bot, Telegram notification, server-helper). All the other IxiGo services run as containers on the mini PC at home; only server-helper runs on the VM.

## Files

| Path | Status | What it is |
| --- | --- | --- |
| `Scripts/jenkins/cs2.tokenised.sh` | Live | Provisioning, run once per VM as root (step 3) |
| `Scripts/jenkins/startCs2ServerAzure.sh` | Live | Boot script: update and start CS2 (step 4) |
| `Scripts/jenkins/installMetaModAndPlugin.sh` | Live | Metamod, CounterStrikeSharp and IxigoPlugin (step 5) |
| `Scripts/jars/startHelper.sh` | Live | `start`, `stop`, `restart`, `status` of the server-helper jar with `nohup`; log `IxigoServerHelper.log` and pid file beside the jar in `~/cs2/jars` |
| `Scripts/Windows/DownloadDemFiles.ps1` | Manual tool | Run on a Windows PC during a game night: `scp`s the demos from `marco@ixigo.selfip.net:/home/marco/cs2/game/csgo/replays` (the running VM, through DynDNS) into its own folder, then, after a Y/N prompt, uploads every `.dem` there to the **production** dem-manager and starts `parse/all`. csgo_util's `docker/test/` has an upload-only copy |
| `README.md`, `Misc/Pictures/ixigo-logo.png` | Docs | Public overview of the CS2 setup |

Before October 2024 the addons were built on a PC and committed as `addons.zip` (scripts in `Scripts/CssSharp/`, removed in December 2026); the VM builds them now.

Only `main` matters: Jenkins and the VM clone it. The remote branches `csgo` and `original` (CSGO era, fully merged into `main`) and `claude-workaround` (one unmerged "temporary fix" of October 2025) are old.

Files are stored with LF in git. On this PC `core.autocrlf` is `true`, so the working tree shows CRLF; that is harmless because Jenkins clones on Linux, but a script copied straight from this PC to a VM needs `sed -i 's/\r$//'` first.

## Contracts that break silently

No test runs these scripts before a real VM does, so check the following whenever something changes:

- **File names and folder.** The Jenkins job copies exactly `Scripts/jenkins/cs2.tokenised.sh`, `startCs2ServerAzure.sh` and `installMetaModAndPlugin.sh`. Renaming or moving one needs the same change in the job (and its backup).
- **Tokens.** `#{STEAM_USER}#`, `#{STEAM_PASSW}#`, `#{SERVER_PASSWORD}#`, `#{STEAM_CSGO_KEY}#` (the GSLT), `#{STEAM_API_KEY}#`, `#{IXIGO_CFG_SRV_USER}#` and `#{IXIGO_CFG_SRV_PW}#` are filled by the job's `sed`, from the parameters the pipeline sends, which come from the pipeline's secret variable group. A new token needs all four places: that variable group, the `curl` in the pipelines repo's `stages/stage-create-cs2-vm.yml`, a job parameter and a `sed` line in the job. `#{RCON_PASSWORD}#` is never filled and nothing reads it today; it stays for the RCON fix in "Known issues". The `sed` uses `/` as delimiter, so a secret containing `/`, `&` or `\` corrupts the result.
- **csgo_util paths.** The plugin is built from `plugins/IxigoPlugin` (output `bin/Debug/net8.0`, so .NET 8, the SDK that `cs2.tokenised.sh` installs), server-helper from the root `pom.xml` with `-pl services/IxigoServerHelper -am` (jar `services/IxigoServerHelper/target/IxigoServerHelper*.jar`). Moving either in csgo_util needs a matching change here, merged at the same time; csgo_util's `CLAUDE.md` states the same from its side.
- **Screen session `cs2`.** Server-helper sends console commands to the screen session named `cs2`, which `rc.local` creates. Renaming it breaks map changes and commands from the UI.
- **`event.txt` path.** The plugin writes `event.txt` in its working folder, `game/bin/linuxsteamrt64`; the boot script resets it there, and server-helper's `rasp` profile in csgo_props reads `${ENV_CSGO_INSTALL_FOLDER}/game/bin/linuxsteamrt64/event.txt`.
- **Env vars in `/etc/profile`**, read by server-helper and the boot script (`sudo -iu marco` gives a login shell): `ENV_STEAM_USER`, `ENV_STEAM_PASSW`, `ENV_STEAM_CSGO_KEY`, `ENV_STEAM_API_KEY`, `ENV_CSGO_INSTALL_FOLDER` (`/home/marco/cs2`), `IXIGO_PROFILE` (`rasp,azure`), `IXIGO_EUREKA_SERVER` (`https://marco.selfip.net/discovery/eureka`), `IXIGO_CONFIG_SERVER_URI` (`https://marco.selfip.net/config`), `IXIGO_CONFIG_SERVER_USER`, `IXIGO_CONFIG_SERVER_PASSW`, `IXIGO_CSGO_PASSW` (the `SERVER_PASSWORD` secret: the players' join password, and in csgo_props an RCON password property), `CSGO_IP`. Server-helper reaches the Config Server and Eureka through those public URLs and registers the VM's public IP, so the proxy on the mini PC calls it at `<ip>:8084`, the port the pipeline opens.
- **User `marco`.** `cs2.tokenised.sh` takes the user from `logname`, but `startCs2ServerAzure.sh` and `installMetaModAndPlugin.sh` hard-code `marco`, which is also the pipeline's `vmUserName`.
- **Upstream downloads.** CounterStrikeSharp's asset name (`with-runtime.*linux`), the HTML of `sourcemm.net`'s download page and the latest `CounterStrikeSharp.API` NuGet package are all fetched live at every VM build, so an upstream change can break the plugin without a commit anywhere. A CS2 update that needs a newer Metamod or CounterStrikeSharp shows up the same way.

## Known issues

- **No RCON on the CS2 server; some UI actions still speak CSGO.** The server starts with `-usercon` but nothing sets `rcon_password`, so rcon-api (on the mini PC) cannot run commands on it; everything that works goes through server-helper's screen input. In csgo_util, the UI's Players page still moves players with the CSGO SourceMod command `sm_move_players` through rcon-api, the RCON page's Game group offers `sm_list_players`, and the Discord bot keeps a CSGO balancing path (`balanceTheTeams`, called only from a commented-out block). Marco decided on 2026-12-18 to fix these for CS2 rather than remove them: csgo_util tickets IX-078 (the Players page moves with `ixigo_move` through server-helper), IX-079 (listing the players on CS2, with a way back for the answer) and IX-080 (balancing by who is really on the server, after IX-079), in its `tracking/backlog.md`. IX-079 may need an RCON password on the server, the reason the `#{RCON_PASSWORD}#` token stays; the plumbing it would need is listed in the pipelines `CLAUDE.md`.
- **Metamod after a CS2 update mid-night.** The early exit when `addons` exists also skips the `gameinfo.gi` patch. If a crash reboot runs `app_update` and the update replaces `gameinfo.gi`, Metamod and the plugin stay off until the next VM. The first boot of a new VM is not affected.
- **Server-helper as an image.** csgo_util's `docs/roadmap.md` proposes running the existing `server-helper` Docker image on the VM instead of building the jar with Maven here; open.

## Testing a change

There is no test environment. `bash -n <script>` catches syntax errors. A full run means merging to `main` (the job only takes `main`), then queuing `deploy-cs2-vm` by hand and `delete-cs2-vm` afterwards (where and with which identity: the pipelines `CLAUDE.md`): the VM is billed, so never leave it running. Provisioning output is in the Jenkins build log of `IxiDeployVm`.

On a running VM (`ssh marco@ixigo.selfip.net` or the IP, with the keys installed by the pipeline): `screen -r cs2` attaches the server console (detach with Ctrl+A, then D; stopping the server reboots the VM), `~/screenlog.0` is the screen log, `~/cs2/jars/IxigoServerHelper.log` is server-helper's log.

## Working here

Commit or push only when Marco asks, on a branch (`marco/<topic>`), merged into `main` through a GitHub pull request. There is no CI in this repo.
