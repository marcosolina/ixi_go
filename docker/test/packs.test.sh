#!/bin/bash
# Tests of the Workshop items the server gives the players: one that cannot be had is left out. In the image, from this
# folder's parent (docker/), with a stand-in for SteamCMD:
#   docker run --rm -v "$PWD:/repo:ro" --entrypoint bash ixigo/cs2-server /repo/test/packs.test.sh
set -u
failed=0
check() { # what, expected, got
    if [ "$2" = "$3" ]; then echo "ok     $1"; else echo "FAILED $1: expected '$2', got '$3'"; failed=1; fi
}
DIR=$(mktemp -d)
CFG="$DIR/multiaddonmanager.cfg"

# It says what SteamCMD says: that the items of $DIR/public are downloaded, and the others not. $DIR/mood changes it
cat > "$DIR/steamcmd.sh" <<'CMD'
#!/bin/bash
here=$(dirname "$0")
mood=$(cat "$here/mood" 2>/dev/null)
times=$(($(cat "$here/times" 2>/dev/null || echo 0) + 1)); echo $times > "$here/times"
folder=$2 asked=
echo "Connecting anonymously to Steam Public...OK"
[ "$mood" = offline ] && { echo "FAILED (No Connection)"; exit 5; }
while [ $# -gt 0 ]; do
    if [ "$1" = +workshop_download_item ]; then
        asked+="${asked:+,}$3"
        if [ "$mood" = late ] && [ $times = 1 ]; then echo "ERROR! Timeout downloading item $3"
        elif grep -qw "$3" "$here/public"; then mkdir -p "$folder/$3"; echo "Success. Downloaded item $3 to \"$folder/$3\" (1 bytes) "
        else echo "ERROR! Download item $3 failed (Access Denied)."; fi
    fi
    shift
done
echo "$asked" >> "$here/asked"
[ "$mood" = stuck ] && sleep 30
[ "$mood" = angry ] && exit 1
exit 0
CMD
chmod +x "$DIR/steamcmd.sh"
packs() { python3 /repo/quake-sounds/packs.py "$CFG" "$DIR/workshop" "${1:-$DIR/steamcmd.sh}" > "$DIR/said" 2>&1 || echo "it failed"; }

run() { # the items that can be downloaded, the installed ones, SteamCMD's mood: what comes out of the two settings
    echo "$1" > "$DIR/public"; echo "${3:-}" > "$DIR/mood"; : > "$DIR/asked"; rm -f "$DIR/times"
    rm -rf "$DIR/workshop"; mkdir -p "$DIR/workshop/content/730"
    { printf '"AppWorkshop"\n{\n\t"WorkshopItemsInstalled"\n\t{\n'
      for i in $2; do mkdir "$DIR/workshop/content/730/$i"; printf '\t\t"%s"\n\t\t{\n\t\t\t"size"\t\t"1"\n\t\t}\n' "$i"; done
      printf '\t}\n\t"WorkshopItemDetails"\n\t{\n\t\t"20"\n\t\t{\n\t\t\t"manifest"\t\t"1"\n\t\t}\n\t}\n}\n'; } > "$DIR/workshop/appworkshop_730.acf"
    printf '// a "note"\nmm_extra_addons \t"10,20"\nmm_client_extra_addons \t"30, 40"\nmm_cache_clients_with_addons\t1\n' > "$CFG"
    packs
    sed -n 's/^mm_.*"\(.*\)"$/[\1]/p' "$CFG" | tr -d '\n'
}
check "all can be had: all stay" "[10,20][30,40]" "$(run "10 20 30 40" "")"
check "and nothing is said" "" "$(cat "$DIR/said")"
check "the rest of the file stays as it was" '// a "note"|mm_cache_clients_with_addons	1' "$(sed -n '1p;4p' "$CFG" | paste -sd'|')"
check "one that cannot be downloaded is left out" "[10][30]" "$(run "10 30" "")"
check "with a warning each" 2 "$(grep -c "WARNING.*left out" "$DIR/said")"
check "after a second try of those alone" "10,20,30,40|20,40" "$(paste -sd'|' "$DIR/asked")"
check "the server's stays when it is there already" "[10,20][30]" "$(run "30" "10 20")"
check "and then is not downloaded" "30,40" "$(head -1 "$DIR/asked")"
check "the players' own have to be downloadable, here or not" "[10,20][]" "$(run "" "10 20 30 40")"
run "" "10 20" > /dev/null; rmdir "$DIR/workshop/content/730/20"
printf 'mm_extra_addons "10,20"\n' > "$CFG"; packs
check "in Steam's list without its files is not here" 'mm_extra_addons "10"' "$(cat "$CFG")"
check "a timeout at the first try" "[10,20][30,40]" "$(run "10 20 30 40" "" late)"
check "an exit code of SteamCMD's, as it has now and then" "[10,20][30,40]" "$(run "10 20 30 40" "" angry)"
check "Steam out of reach: what is here stays" "[10][]" "$(run "10 20 30 40" "10" offline)"
check "SteamCMD never ends: what it had downloaded counts" "[10,20][30,40]" "$(PACKS_TIMEOUT=1 run "10 20 30 40" "" stuck)"
run "10 20 30 40" "10" > /dev/null; printf 'mm_extra_addons "10,20"\n' > "$CFG"; packs "$DIR/not-there"
check "and nothing of it goes on" 0 "$(pgrep -fc 'sleep 30')"
check "no SteamCMD" 'mm_extra_addons "10"' "$(cat "$CFG")"
run "10 20 30 40" "" > /dev/null; rm -r "$DIR/workshop"; printf 'mm_extra_addons "10"\n' > "$CFG"; packs
check "a first start, without the game's folder" 'mm_extra_addons "10"' "$(cat "$CFG")"
check "nothing is left behind" 0 "$(find /tmp -mindepth 2 -maxdepth 2 -type d -name '[1-4]0' | wc -l)"
check "our own settings are understood" "3461824328 3868202616" "$(tr -d '\r' < /repo/quake-sounds/multiaddonmanager.cfg | sed -n 's/^mm_.*extra_addons[ \t]*"\(.*\)"$/\1/p' | paste -sd' ')"
exit $failed
