#!/bin/bash
# Starts the CS2 dedicated server in the container (see README.md), as the Azure VM's boot script did:
# 1. moves old demos out of the folder server-helper uploads from, resets event.txt;
# 2. starts server-helper beside the game, when its settings are in .env;
# 3. installs or updates CS2 into the volume with SteamCMD (anonymous login, no Steam account needed);
# 4. installs the newest Metamod and CounterStrikeSharp, plus our IxigoPlugin from the image, and the Quake sounds, unless
#    the server fell with them;
# 5. applies the game night settings and the passwords;
# 6. runs the server inside the screen session "cs2", the console server-helper types commands into
#    (screen -S cs2 -X stuff), with the console copied to the container's log.
# The container ends when the server does, and Compose's restart policy starts it again, update included. When the server
# fell with the Quake sounds on, the next start can leave them out (after_the_server).
set -u

CS2_DIR=/home/steam/cs2
STEAMCMD=/home/steam/steamcmd/steamcmd.sh
HELPER_DIR=/home/steam/server-helper
# How the server fared with the Quake sounds (below)
SOUNDS_STATE="$CS2_DIR/quake-sounds-state"

# The header our services recognise each other's calls by (csgo_util, docs/security.md): the time and its signature with
# each key of IXIGO_SECURITY_KEYS, never a key. It holds for five minutes, so each call gets its own.
signed() {
    local now key value
    now=${1:-$(date +%s)}
    value=$now
    for key in ${IXIGO_SECURITY_KEYS//,/ }; do
        value+=".$(printf 'ixigo-service:%s' "$now" | openssl dgst -sha256 -hmac "$key" | awk '{print $NF}')"
    done
    echo "X-Ixigo-Signature: $value"
}

# Events and calls to the IxiGo services go through their gateway (IXIGO_GATEWAY_URL in .env, for example
# http://<mini PC>:8763/ixigoproxy). Empty: none is sent. A failed call never stops the server.
send_event() {
    [ -n "${IXIGO_GATEWAY_URL:-}" ] || return 0
    curl -fsS -m 10 -o /dev/null -X POST "$IXIGO_GATEWAY_URL/ixigo-event-dispatcher/eventsdispatcher/event" -H "$(signed)" \
        -H 'Content-Type: application/json' --data-raw "{\"event_name\": \"$1\"}" \
        && echo "Event sent: $1" || echo "WARNING: event $1 not sent"
}

# A message to the group's Telegram, sent by the notification service on Mondays only. Title and text without quotes.
send_telegram() {
    [ -n "${IXIGO_GATEWAY_URL:-}" ] || return 0
    curl -fsS -m 10 -o /dev/null -X POST "$IXIGO_GATEWAY_URL/ixigo-notification/notification/telegram" -H "$(signed)" \
        -H 'Content-Type: application/json' --data-raw "{\"title\": \"$1\", \"message\": \"$2\"}" \
        && echo "Telegram told" || { echo "WARNING: Telegram not told"; return 1; }
}

# "entrypoint.sh event <name>", run in the container by the scheduler (compose.yml), sends one event and ends
if [ "${1:-}" = event ]; then
    send_event "$2"
    exit 0
fi

# Stopped or restarted by somebody before the server runs: as when it does (after_the_server). Bash gets to it when the
# command it is waiting for has ended.
trap 'rm -f "$SOUNDS_STATE"; echo "Stopped while starting, as asked"; exit 143' TERM INT

# Demos. server-helper uploads every Monday demo of the replays folder it has not sent since it started, and
# keeps that list in memory only: on a server that runs for weeks, each restart would send old nights again.
# The demos of past days were sent by then (at warm-up and at the "shutdown" event after the game night),
# so they move to an archive folder in the same volume. The replays folder must exist before the first match
# is recorded: server-helper fails to list it otherwise.
REPLAYS="$CS2_DIR/game/csgo/replays"
ARCHIVE="$CS2_DIR/replays-archive"
mkdir -p "$REPLAYS" "$ARCHIVE"
find "$REPLAYS" -maxdepth 1 -name '*.dem' -mtime +0 -exec mv -t "$ARCHIVE" {} +

# The plugin writes each game event to event.txt in the game's working folder; server-helper reads it
EVENT_DIR="$CS2_DIR/game/bin/linuxsteamrt64"
mkdir -p "$EVENT_DIR"
echo "NO" > "$EVENT_DIR/event.txt"

# server-helper (csgo_util's IxigoServerHelper, copied from its image): events to the dispatcher, demo
# uploads, console commands from the UI and the Discord bot (typed into screen "cs2"), DynDNS. It reads
# csgo_props through the Config Server, so it needs the Config Server and Eureka settings of .env. When it
# stops, it starts again after 30 seconds; its output goes to the container's log with a prefix.
start_server_helper() {
    if [ -z "${IXIGO_CONFIG_SERVER_URI:-}" ] || [ -z "${IXIGO_EUREKA_SERVER:-}" ]; then
        echo "server-helper not started: IXIGO_CONFIG_SERVER_URI or IXIGO_EUREKA_SERVER is empty"
        return 0
    fi
    mkdir -p "$HELPER_DIR"
    (
        cd "$HELPER_DIR" || exit 1
        while :; do
            JAVA_TOOL_OPTIONS="${SERVER_HELPER_JAVA_OPTIONS:--Xmx1g -XX:+ExitOnOutOfMemoryError}" \
                java -jar /opt/server-helper/app.jar 2>&1 | sed -u 's/^/[server-helper] /'
            echo "[server-helper] stopped, starting it again in 30 seconds"
            sleep 30
        done
    ) &
    echo "server-helper started"
}
start_server_helper

update_cs2() {
    local attempt
    for attempt in 1 2 3; do
        # Waited for from here and not run in the foreground, or a stop would only be heard once SteamCMD has ended
        "$STEAMCMD" +force_install_dir "$CS2_DIR" +login anonymous +app_update 730 +quit &
        wait $! && return 0
        echo "SteamCMD failed (attempt $attempt of 3)"
        sleep 10
    done
    return 1
}

send_event start_installing_csgo
echo "Installing or updating CS2 in $CS2_DIR"
if ! update_cs2; then
    if [ -x "$CS2_DIR/game/cs2.sh" ]; then
        echo "WARNING: CS2 could not be updated, starting the version already installed"
    else
        echo "ERROR: CS2 is not installed and SteamCMD failed"
        exit 1
    fi
fi

# Metamod 2.0 and CounterStrikeSharp, the newest at every start (as the Azure VM gets them), plus our
# IxigoPlugin from the image. A CS2 update often needs new builds of both, so they follow the restart.
# When a download fails, the add-ons already installed stay.
install_addons() {
    local tmp mm css
    tmp=$(mktemp -d)
    mm=$(curl -fsSL https://mms.alliedmods.net/mmsdrop/2.0/mmsource-latest-linux) \
        && curl -fsSL "https://mms.alliedmods.net/mmsdrop/2.0/$mm" | tar -xz -C "$tmp" \
        || { echo "Metamod download failed"; rm -rf "$tmp"; return 1; }
    css=$(curl -fsSL https://api.github.com/repos/roflmuffin/CounterStrikeSharp/releases/latest \
            | grep -o -E '"browser_download_url": *"[^"]*with-runtime-linux[^"]*\.zip"' | head -1 | cut -d'"' -f4)
    [ -n "$css" ] && curl -fsSL -o "$tmp/css.zip" "$css" && unzip -q -o "$tmp/css.zip" -d "$tmp" \
        || { echo "CounterStrikeSharp download failed"; rm -rf "$tmp"; return 1; }
    mkdir -p "$tmp/addons/counterstrikesharp/plugins/IxigoPlugin"
    cp -r /opt/ixigo-plugin/. "$tmp/addons/counterstrikesharp/plugins/IxigoPlugin/"
    cp -r "$tmp/addons" "$CS2_DIR/game/csgo/"
    echo "Installed $mm, $(basename "$css") and IxigoPlugin"
    rm -rf "$tmp"
}
if ! install_addons; then
    echo "WARNING: add-ons not updated, the ones already installed (if any) stay"
fi

# The Quake sounds (README.md, "The Quake sounds"): MultiAddonManager, a native add-on that has the players download the
# pack, and cs2-quake-sounds from the image, which plays them. MultiAddonManager has to be built anew for most CS2
# updates, and until it is it can bring the server down, so a game night must do without them: SOUNDS_STATE says how the
# server fared with them since somebody last restarted it.
#   (no file)       it did not fall
#   fell            it fell once, more than five minutes after a start
#   left-out        they are left out, and Telegram does not know yet
#   left-out-told   they are left out, and Telegram knows
ADDONS="$CS2_DIR/game/csgo/addons"
SOUNDS_ON=no

install_sounds() {
    local tmp url quake="$ADDONS/counterstrikesharp"
    # Its .vdf is what makes Metamod load it; a copy stays beside it for a start without a download
    local vdf=metamod/multiaddonmanager.vdf copy=multiaddonmanager/multiaddonmanager.vdf
    tmp=$(mktemp -d)
    # steamrt3: the build for a system as old as this image
    url=$(curl -fsSL https://api.github.com/repos/Source2ZE/MultiAddonManager/releases/latest \
            | grep -o -E '"browser_download_url": *"[^"]*steamrt3[^"]*\.tar\.gz"' | head -1 | cut -d'"' -f4)
    if [ -n "$url" ] && curl -fsSL -o "$tmp/mam.tar.gz" "$url" && tar -xzf "$tmp/mam.tar.gz" -C "$tmp" \
            && [ -f "$tmp/addons/$vdf" ] && [ -f "$tmp/addons/multiaddonmanager/bin/multiaddonmanager.so" ]; then
        cp -r "$tmp/addons" "$CS2_DIR/game/csgo/"
        cp "$ADDONS/$vdf" "$ADDONS/$copy"
        echo "Installed $(basename "$url")"
    elif [ -f "$ADDONS/$copy" ]; then
        cp "$ADDONS/$copy" "$ADDONS/$vdf"
        echo "WARNING: MultiAddonManager download failed, the one already installed stays"
    else
        echo "WARNING: MultiAddonManager download failed and none is installed: no Quake sounds"
        rm -rf "$tmp"
        return 1
    fi
    rm -rf "$tmp"
    mkdir -p "$CS2_DIR/game/csgo/cfg/multiaddonmanager" "$quake/plugins"
    cp /opt/quake-sounds/multiaddonmanager.cfg "$CS2_DIR/game/csgo/cfg/multiaddonmanager/"
    # A Workshop item that cannot be had would have the server load its map again without end. Waited for as SteamCMD is above
    python3 /opt/quake-sounds/packs.py "$CS2_DIR/game/csgo/cfg/multiaddonmanager/multiaddonmanager.cfg" \
        "$CS2_DIR/game/bin/linuxsteamrt64/steamapps/workshop" "$STEAMCMD" &
    wait $! || echo "WARNING: the Workshop items were not checked"
    rm -rf "$quake/plugins/QuakeSounds"
    cp -r /opt/quake-sounds/QuakeSounds "$quake/plugins/"
    python3 /opt/quake-sounds/merge-settings.py /opt/quake-sounds/QuakeSounds.json "$quake/configs/plugins/QuakeSounds/QuakeSounds.json"
}

# The settings stay, with the players' choices in them
remove_sounds() {
    rm -rf "$ADDONS/metamod/multiaddonmanager.vdf" "$ADDONS/counterstrikesharp/plugins/QuakeSounds"
}

wanted=${QUAKE_SOUNDS:-on}
case "${wanted,,}/$(cat "$SOUNDS_STATE" 2>/dev/null)" in
    off/* | no/* | false/* | 0/*)
        echo "Quake sounds: off (QUAKE_SOUNDS)"
        remove_sounds
        ;;
    */left-out*)
        echo "WARNING: the server fell with the Quake sounds on, so it starts without them until its next restart"
        remove_sounds
        # Once, however often the server starts again
        if [ "$(cat "$SOUNDS_STATE")" = left-out ] \
                && send_telegram "CS2 server" "The server fell with the Quake sounds on, so it is back without them. The next weekly restart tries them again."; then
            echo left-out-told > "$SOUNDS_STATE"
        fi
        ;;
    *)
        if install_sounds; then SOUNDS_ON=yes; else remove_sounds; fi
        ;;
esac

# Metamod is loaded through a search path in gameinfo.gi, right after Game_LowViolence. A CS2 update can
# rewrite the file, so the line is checked at every start.
GAMEINFO="$CS2_DIR/game/csgo/gameinfo.gi"
if ! grep -q "csgo/addons/metamod" "$GAMEINFO"; then
    sed -i -e '/Game_LowViolence/a\			Game	csgo/addons/metamod' "$GAMEINFO"
fi

# The vote for the next map (README.md): our own map group, from the list the installed IxigoPlugin goes by. Without it the
# server starts with Valve's group, as it always did, and the plugin leaves the vote to the game.
MAP_GROUP=mg_active
if python3 /opt/map-group.py "$ADDONS/counterstrikesharp/plugins/IxigoPlugin/maps.json" "$CS2_DIR/game/csgo/gamemodes_server.txt"; then
    MAP_GROUP=mg_ixigo
else
    echo "WARNING: no map group of ours, the vote for the next map has Valve's"
fi

# Game night settings, as on the Azure VM (Scripts/jenkins/startCs2ServerAzure.sh). Valve's file has no
# newline at its end, so a plain append glues the first setting to its last line ("sv_sellback_enabled
# 1mp_defuser_allocation 2", which CS2 rejects): remove our settings wherever they are, glued copies
# included, end the file with a newline, then append them.
SERVER_FILE="$CS2_DIR/game/csgo/cfg/gamemode_competitive.cfg"
sed -i -E 's/(^|[^a-z_])(mp_defuser_allocation|mp_free_armor|mp_maxrounds)( .*)?$/\1/' "$SERVER_FILE"
sed -i -e '$a\' "$SERVER_FILE"
printf '%s\n' "mp_defuser_allocation 2" "mp_free_armor 2" "mp_maxrounds 15" >> "$SERVER_FILE"

# +ip 0.0.0.0: in a container CS2 must listen on every address, or RCON refuses connections
ARGS=(-dedicated -port 27015 -console -usercon -secure +ip 0.0.0.0
      +game_type 0 +game_mode 1 +mapgroup "$MAP_GROUP" +map de_inferno
      +tv_enable 1 +tv_autorecord 1 +mp_maxrounds 15 +mp_free_armor 2)

# Settings from .env (see .env.example), each passed only when set
if [ -n "${CS2_GSLT:-}" ]; then
    ARGS+=(+sv_setsteamaccount "$CS2_GSLT")
else
    echo "WARNING: CS2_GSLT is empty, the server runs for the LAN only (sv_lan 1)"
    ARGS+=(+sv_lan 1)
fi
# The passwords go into a cfg file only its owner can read, and the command line only names it: whatever
# is on the command line shows in every process listing and in CounterStrikeSharp's log, which prints the
# whole command line at start. The file is rewritten at every start and read once, so rcon_password is set
# only once (CS2 closes every RCON connection when it is set again). A quote, a semicolon or a line break
# would end the cfg value early, so a password holding one is refused.
PASSWORD_CFG="$CS2_DIR/game/csgo/cfg/ixigo_passwords.cfg"
cfg_safe() { [[ "$1" != *[\"\;$'\n'$'\r']* ]]; }
(umask 077 && : > "$PASSWORD_CFG")
if [ -z "${CS2_SERVER_PASSWORD:-}" ]; then
    echo "WARNING: CS2_SERVER_PASSWORD is empty, the server will not ask for a password"
elif ! cfg_safe "$CS2_SERVER_PASSWORD"; then
    echo "WARNING: CS2_SERVER_PASSWORD holds a quote, a semicolon or a line break, so it is not set and the server will not ask for a password"
else
    printf 'sv_password "%s"\n' "$CS2_SERVER_PASSWORD" >> "$PASSWORD_CFG"
fi
if [ -z "${CS2_RCON_PASSWORD:-}" ]; then
    echo "WARNING: CS2_RCON_PASSWORD is empty, RCON will refuse every login"
elif [ "$CS2_RCON_PASSWORD" = "${CS2_SERVER_PASSWORD:-}" ]; then
    echo "WARNING: the RCON password equals the join password, so it is not set and RCON will refuse every login"
elif ! cfg_safe "$CS2_RCON_PASSWORD"; then
    echo "WARNING: CS2_RCON_PASSWORD holds a quote, a semicolon or a line break, so it is not set and RCON will refuse every login"
else
    printf 'rcon_password "%s"\n' "$CS2_RCON_PASSWORD" >> "$PASSWORD_CFG"
fi
ARGS+=(+exec ixigo_passwords.cfg)

# As on the VM: the Discord bot announces the server on a Monday, and dem-manager retries the demos it
# could not parse before
send_event start_csgo
if [ -n "${IXIGO_GATEWAY_URL:-}" ]; then
    curl -fsS -m 10 -o /dev/null -X POST "$IXIGO_GATEWAY_URL/ixigo-dem-manager/demmanager/parse/failed" -H "$(signed)" \
        || echo "WARNING: dem-manager's retry of the failed demos not started"
fi

cd "$CS2_DIR/game"
echo "Starting CS2 in the screen session cs2"
# The console goes to a log file (screen points its own output at /dev/null once detached), and tail
# copies that file to the container's standard output (docker logs). The file starts empty at every start.
CONSOLE_LOG=/tmp/cs2-console.log
: > "$CONSOLE_LOG"
# The Game Server Login Token is still on the command line, so sed masks it in docker logs.
tail -n 0 -F "$CONSOLE_LOG" | sed -u -E 's/(\+sv_setsteamaccount )[^ ]+/\1<protected>/g' &

# Said when the server is gone. Stopped or restarted by somebody (docker stop, the weekly restart): what happened before
# counts no more, and the next start has the sounds again. Fallen with the sounds on: they are left out when that was
# within five minutes of its start, or when it is the second time in six hours: an empty server sleeps, so an add-on can
# also bring it down when the first player joins, hours after the start.
after_the_server() {
    if [ "$STOPPING" = yes ]; then
        rm -f "$SOUNDS_STATE"
        echo "CS2 stopped, as asked"
        return
    fi
    echo "WARNING: CS2 ended by itself (code $1) after $2 seconds"
    [ "$SOUNDS_ON" = yes ] || return
    if [ "$2" -lt 300 ] || { [ "$(cat "$SOUNDS_STATE" 2>/dev/null)" = fell ] && [ -n "$(find "$SOUNDS_STATE" -mmin -360)" ]; }; then
        echo left-out > "$SOUNDS_STATE"
        echo "The next start leaves the Quake sounds out"
    else
        echo fell > "$SOUNDS_STATE"
    fi
}

# -D -m: a new detached session, without forking, so this script knows when the server ends, and ends with it. It is the
# container's main process, the one docker stop asks: screen gets the request passed on, and the server ends with it.
# screen's own code says nothing of the game's, which goes through a file.
STOPPING=no
started=$SECONDS
GAME_CODE=/tmp/cs2-code
rm -f "$GAME_CODE"
screen -D -m -S cs2 -L -Logfile "$CONSOLE_LOG" bash -c '"$@"; echo $? > /tmp/cs2-code' cs2 ./cs2.sh "${ARGS[@]}" &
screen_pid=$!
trap 'STOPPING=yes; kill -TERM "$screen_pid" 2>/dev/null' TERM INT
wait "$screen_pid"
# A signal ends the wait before the server has ended
while kill -0 "$screen_pid" 2>/dev/null; do wait "$screen_pid"; done
lived=$((SECONDS - started))
code=$(cat "$GAME_CODE" 2>/dev/null)
# The game's last words, which say why it fell, on their way to the container's log
[ "$STOPPING" = yes ] || sleep 2
after_the_server "${code:-unknown}" "$lived"
exit "${code:-1}"
