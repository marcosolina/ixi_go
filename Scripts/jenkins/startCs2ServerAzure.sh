#!/bin/bash

# load env variables
export BASH_ENV=/etc/bash.bashrc

STEAMAPPID=730
LOGGED_USER=marco
HOMEDIR="/home/${LOGGED_USER}"
CS2_DIR="${HOMEDIR}/cs2"
SERVER_HELPER_SCRIPT=$CS2_DIR/jars/startHelper.sh
STEAMCMDDIR="${HOMEDIR}/steamcmd"
SERVER_FILE="${CS2_DIR}/game/csgo/cfg/gamemode_competitive.cfg"

# Events stuff
EVENT_DIR=$CS2_DIR/game/bin/linuxsteamrt64
EVENT_FILE=$EVENT_DIR/event.txt

mkdir -p $EVENT_DIR
echo "NO" > $EVENT_FILE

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

$SERVER_HELPER_SCRIPT start

HOST_IP=$(hostname -I | awk '{print $1}')

curl --location --request POST "https://marco.selfip.net/ixigoproxy/ixigo-event-dispatcher/eventsdispatcher/event" --header "$(signed)" --header 'Content-Type: application/json' --data-raw "{\"event_name\": \"start_installing_csgo\"}"

${STEAMCMDDIR}/steamcmd.sh +force_install_dir "${CS2_DIR}" \
                                +login "${ENV_STEAM_USER}" "${ENV_STEAM_PASSW}"\
                                +app_update "${STEAMAPPID}" \
                                +quit

${HOMEDIR}/installMetaModAndPlugin.sh

curl --location --request POST "https://marco.selfip.net/ixigoproxy/ixigo-event-dispatcher/eventsdispatcher/event" --header "$(signed)" --header 'Content-Type: application/json' --data-raw "{\"event_name\": \"start_csgo\"}"
curl --location --request POST "https://marco.selfip.net/ixigoproxy/ixigo-dem-manager/demmanager/parse/failed" --header "$(signed)"

# Game night settings. Valve's file has no newline at its end, so a plain append glued the first
# setting to its last line ("sv_sellback_enabled 1mp_defuser_allocation 2", which CS2 rejects, so
# CTs got no free defuse kits): remove our settings wherever they are, glued copies included, end the
# file with a newline, then append them.
sed -i -E 's/(^|[^a-z_])(mp_defuser_allocation|mp_free_armor|mp_maxrounds)( .*)?$/\1/' $SERVER_FILE
sed -i -e '$a\' $SERVER_FILE
printf '%s\n' "mp_defuser_allocation 2" "mp_free_armor 2" "mp_maxrounds 15" >> $SERVER_FILE

# Passwords: the SERVER_PASSWORD and RCON_PASSWORD secrets, written to
# /etc/profile as IXIGO_CSGO_PASSW (join) and IXIGO_RCON_PASSW (RCON) at
# provisioning. Each is passed only when it is filled in: an empty value
# never reaches the command line, and a placeholder the Jenkins job did
# not replace (#{...}#, public in this repo) never becomes a password.
is_filled() { [ -n "$1" ] && [[ "$1" != *'#{'* ]]; }

PASSWORD_ARGS=()
if is_filled "$IXIGO_CSGO_PASSW"; then
    PASSWORD_ARGS+=(+sv_password "$IXIGO_CSGO_PASSW")
else
    echo "WARNING: IXIGO_CSGO_PASSW is empty or not filled in, the server will not ask for a password"
fi
if ! is_filled "$IXIGO_RCON_PASSW"; then
    echo "WARNING: IXIGO_RCON_PASSW is empty or not filled in, RCON will refuse every login"
elif [ "$IXIGO_RCON_PASSW" = "$IXIGO_CSGO_PASSW" ]; then
    echo "WARNING: the RCON password equals the join password, so it is not set and RCON will refuse every login"
else
    PASSWORD_ARGS+=(+rcon_password "$IXIGO_RCON_PASSW")
fi

cd $CS2_DIR/game

./cs2.sh -dedicated \
        "${PASSWORD_ARGS[@]}" \
        -port 27015 \
        -console \
        -usercon \
        -secure \
        +tv_enable 1 \
        +tv_autorecord 1 \
        +ip $HOST_IP \
        +game_type 0 \
        +game_mode 1 \
        +mapgroup mg_active \
        +map de_inferno \
        +mp_maxrounds 15 \
        +mp_free_armor 2 \
        +sv_setsteamaccount $ENV_STEAM_CSGO_KEY
        

#curl --location --request POST "https://marco.selfip.net/ixigoproxy/ixigo-event-dispatcher/eventsdispatcher/event" --header 'Content-Type: application/json' --data-raw "{\"event_name\": \"shutdown\"}"

# Give the service some time to
# process the last DEM file
#echo "Wait for 60 seconds"
#sleep 60

#$SERVER_HELPER_SCRIPT stop

# Reboot the server in case it has crashed
sudo reboot now