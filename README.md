# IxiGo CS2 server

![Logo](./Misc/Pictures/ixigo-logo.png)

Scripts that set up and run the CS2 dedicated server we use for our weekly game nights with friends.

The server is a new Azure VM every Monday: an Azure pipeline creates it, a Jenkins job copies these scripts onto it, and they install CS2, Metamod, CounterStrikeSharp, our plugin and the IxiGo server helper. At the end of the night the pipeline deletes the VM. Everything is built from the `main` branch, so a change merged here reaches the server the next time the VM is created.

## Related repositories

- [IxiGo Utils](https://github.com/marcosolina/csgo_util): the IxiGo services (stats from the demos, balanced teams, Discord bot, web UI), the CS2 plugin and the server helper that these scripts build on the VM
- [csgo_props](https://github.com/marcosolina/csgo_props): the configuration of the IxiGo services, the server helper included
- The Azure pipelines that create and delete the VM live in a private Azure DevOps repository

## Scripts

| Script | What it does |
| --- | --- |
| `Scripts/jenkins/cs2.tokenised.sh` | One-time setup of a new VM, run as root: packages, server helper build, SteamCMD, environment variables, start at boot. The Jenkins job fills in the `#{...}#` placeholders before copying it |
| `Scripts/jenkins/startCs2ServerAzure.sh` | Runs at every boot inside the `screen` session `cs2`: updates CS2 through SteamCMD, installs the plugins, starts the server, and reboots the VM when the server stops |
| `Scripts/jenkins/installMetaModAndPlugin.sh` | Installs the latest Metamod and CounterStrikeSharp and builds our `IxigoPlugin` from IxiGo Utils |
| `Scripts/jars/startHelper.sh` | Starts and stops the IxiGo server helper jar |
| `Scripts/Windows/DownloadDemFiles.ps1` | From a Windows PC: copies the demos from the running server, then optionally uploads them to the IxiGo dem manager and starts their parsing |

## Requirements

- [Steam Game Server Login Token (GSLT)](https://steamcommunity.com/dev/managegameservers) for app 730
- [Steam Web API Key](https://steamcommunity.com/dev/apikey)
- SSH access to the VM: your public key must be in the pipeline's variables before the VM is created (generate one with `ssh-keygen`; the keys go to `~/.ssh` on Linux and `%USERPROFILE%\.ssh` on Windows)

## Useful commands

```bash
# Attach to the server console on the VM
screen -r cs2
# Detach again: Ctrl+A, then D (stopping the server reboots the VM)

# Remove Windows line endings from a script before running it on Linux
sed -i -e 's/\r$//' <script_name>
```

## Workshop maps

The maps offered on the server page of the IxiGo UI, Workshop items included, are listed in IxiGo Utils (`tools/maps/workshop-maps.json`). The server downloads a Workshop map the first time `host_workshop_map <id>` asks for it, into `game/bin/linuxsteamrt64/steamapps/workshop/content/730`.
