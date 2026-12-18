# How the game night runs

From the game night of 2026-12-21, everything runs on one computer at home: the **mini PC** (192.168.1.24). It runs the IxiGo website, the Discord bot and the statistics, as before, and now the CS2 game server too. The Azure VM is only a spare for emergencies.

This page explains it with pictures and simple words. The diagrams show on GitHub. For more detail: [`docker/README.md`](../docker/README.md) (the game server) and csgo_util's `CLAUDE.md` (the IxiGo services).

## Words used on this page

| Word | Meaning |
| --- | --- |
| Container | A program packed with everything it needs. Docker runs it, separated from the rest of the computer |
| Project | A group of containers started together. The mini PC has two for IxiGo: `cs2-server` and `ixigo` |
| server-helper | A small IxiGo program that must sit next to the game. It reads what happens in the game, uploads the match recordings (demos) and types commands into the game |
| Gateway | The front door of the IxiGo services. They all talk to each other through it |
| Eureka | The address book of the IxiGo services: each one writes down where it can be reached |
| DynDNS | Keeps the name `ixigo.selfip.net` pointing at the home internet connection |
| Event | A short message such as "warm-up started" or "server ready" |
| RCON | A way to send commands to the game over the network, protected by a password |
| GSLT | A token from Steam that lets the game server run as a real internet server |

## The big picture

```mermaid
flowchart LR
    players["Players<br/>(CS2 game)"]
    browser["People in a browser<br/>(IxiGo website)"]
    discord["Discord"]

    subgraph home["Home"]
        router["Router<br/>only the game port is open"]
        subgraph minipc["Mini PC 192.168.1.24"]
            subgraph cs2project["Project cs2-server"]
                game["CS2 game<br/>+ IxiGo plugin"]
                helper["server-helper"]
                scheduler["Weekly jobs"]
            end
            subgraph ixigoproject["Project ixigo"]
                gateway["Gateway"]
                services["Website, Discord bot,<br/>statistics, database ..."]
            end
        end
    end

    players -->|"ixigo.selfip.net"| router
    router --> game
    browser -->|"marco.selfip.net"| gateway
    gateway <--> services
    services -->|"Discord bot"| discord
    helper <-->|"events, demos, commands"| gateway
    helper -->|"types commands"| game
    services -.->|"RCON, home network only"| game
    scheduler -->|"Monday restart"| game
```

In simple words:

- **The game** and **server-helper** live together in one container, `cs2-server`. A second small container, `cs2-scheduler`, does two jobs every week.
- **The rest of IxiGo** (website, Discord bot, statistics, database) lives in the `ixigo` project, as before.
- **From the internet, only the game can be reached.** The router lets the game port in (UDP 27015) and nothing else from this project. RCON and server-helper stay inside the home network.

## Who talks to whom

```mermaid
flowchart TD
    plugin["IxiGo plugin<br/>inside the game"] -->|"writes each event<br/>into a file"| helper["server-helper"]
    helper -->|"sends the event"| dispatcher["Event dispatcher"]
    dispatcher --> bot["Discord bot"]
    dispatcher --> telegram["Telegram messages"]
    dispatcher --> helper
    bot -->|"balance the teams:<br/>ixigo_move"| helper
    website["IxiGo website"] -->|"change map,<br/>other commands"| helper
    helper -->|"types the command<br/>into the game console"| plugin
    helper -->|"uploads the demos"| demmanager["Demo manager"]
    demmanager -->|"reads the demos"| database["Database"]
    database --> website
    rcon["RCON service"] -.->|"commands with a password<br/>(after csgo_util's next release)"| plugin
```

- Everything goes **through the gateway**, and the services find each other in **Eureka**: server-helper is written there as `192.168.1.24:8089`.
- The plugin is the only part that **sees what happens** in the game and the only part that can **move players between teams**.
- server-helper is the **bridge** between the game and the rest of IxiGo.

## A Monday, step by step

```mermaid
sequenceDiagram
    participant S as Weekly jobs
    participant G as Game server
    participant H as server-helper
    participant I as IxiGo (bot, Telegram)
    participant P as Players

    Note over S,P: Monday 17:30
    S->>G: restart
    G->>H: start
    H->>H: write its address in Eureka,<br/>point ixigo.selfip.net at home
    G->>I: "start_installing_csgo" (Telegram: Updating CSGO)
    G->>G: download the newest CS2,<br/>Metamod and CounterStrikeSharp
    G->>I: "start_csgo" (Discord: The server is ready)
    G->>G: start the game with the passwords

    Note over S,P: Evening
    P->>G: password ... then connect ixigo.selfip.net
    G->>H: warm-up started
    H->>I: event
    I->>H: ixigo_move ... (balanced teams)
    H->>G: move the players
    H->>I: upload the finished demos

    Note over S,P: Tuesday 04:00
    S->>H: "shutdown" event
    H->>I: upload the last demos
```

- The restart takes **about 30 seconds**, or **a few minutes** when Valve released a CS2 update.
- The server **stays on all week**. Anyone with the password can play, but only the **Monday** demos are uploaded for the statistics.

## How things get updated

```mermaid
flowchart TD
    csgoutil["csgo_util on GitHub"] -->|"Jenkins builds"| registry["Private image store"]
    registry -->|"ci-deploy.sh"| ixigo["Project ixigo<br/>restarted automatically"]

    ixigogit["ixi_go on GitHub"] -->|"by hand on the mini PC<br/>(command below)"| image["New cs2-server image"]
    csgoutil -->|"IxiGo plugin"| image
    registry -->|"server-helper"| image

    monday["Every start,<br/>so every Monday"] -->|"newest CS2, Metamod,<br/>CounterStrikeSharp"| game["Game server"]
    image --> game
```

- **The IxiGo services** update by themselves when csgo_util changes, through Jenkins, as before.
- **The game server does not.** A change to the plugin or to server-helper in csgo_util, or to this repo's `docker/` folder, reaches it only when someone runs, on the mini PC:

  ```bash
  cd ~/ixi_go/docker && git pull && docker compose up -d --build
  ```

- **CS2 itself** and its two add-ons update at every start, so the Monday restart keeps them current.
- Until csgo_util's next release, Jenkins refuses to deploy the IxiGo services while server-helper runs (it thinks a game night is on), so a deploy needs the job's "force" option. After that release it only refuses on Mondays, or when real players are on the server.

## Settings and passwords

```mermaid
flowchart LR
    stackenv["~/ixigo/.env<br/>settings of the IxiGo services"]
    script["Set-ServerEnv.ps1<br/>run from a Windows PC"]
    serverenv["~/ixi_go/docker/.env<br/>settings of the game server"]
    you["You type:<br/>Steam token (GSLT),<br/>join password"]

    stackenv -->|"copies the shared settings"| script
    you --> script
    script -->|"writes"| serverenv
```

- Each project has its **own settings file** on the mini PC. Only its owner can read it, and it is never put on GitHub.
- **The RCON password must be the same in both files**: `IXIGO_RCON_PASSW` in `~/ixigo/.env` and `CS2_RCON_PASSWORD` in the game server's file.
- After changing a shared setting in `~/ixigo/.env`, run the script again and let it restart the server.

## When something goes wrong

Run these on the mini PC, in `~/ixi_go/docker`:

| I want to | Command |
| --- | --- |
| Restart the server (also updates CS2) | `docker restart cs2-server` |
| See what the server is doing | `docker logs -f cs2-server` |
| Type in the game console | `docker exec -it cs2-server screen -r cs2`, then Ctrl+A and D to leave |
| Check the weekly jobs ran | `docker logs cs2-scheduler` |
| Stop everything | `docker compose stop` |

**If the mini PC cannot host a night**, use the Azure VM spare:

```mermaid
flowchart LR
    stop["Step 1<br/>Stop the game server<br/>docker compose stop"] --> deploy["Step 2<br/>Run the deploy pipeline<br/>by hand in Azure DevOps"]
    deploy --> night["Step 3<br/>Game night<br/>on the Azure VM"]
    night --> delete["Step 4<br/>Run the delete pipeline<br/>by hand"]
    delete --> start["Step 5<br/>Start the game server again<br/>docker compose up -d"]
```

Never run both at the same time: they would fight over the name `ixigo.selfip.net` and over the address book (Eureka).
