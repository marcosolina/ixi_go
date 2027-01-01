#!/bin/bash
# Tests of the Quake sounds' part of the CS2 server: what the start script remembers after a fall, and the settings that
# keep the players' choices. In the image, from this folder's parent (docker/), without starting a server:
#   docker run --rm -v "$PWD:/repo:ro" --entrypoint bash ixigo/cs2-server /repo/test/quake-sounds.test.sh
set -u
failed=0
check() { # what, expected, got
    if [ "$2" = "$3" ]; then echo "ok     $1"; else echo "FAILED $1: expected '$2', got '$3'"; failed=1; fi
}

# The script's own function, and nothing else of it
eval "$(tr -d '\r' < /repo/entrypoint.sh | sed -n '/^after_the_server() {/,/^}/p')"
SOUNDS_STATE=$(mktemp -u)
after() { # what, expected state, stopped by somebody, sounds on, seconds it lived, state before, its age
    rm -f "$SOUNDS_STATE"
    if [ "$6" != none ]; then echo "$6" > "$SOUNDS_STATE"; touch -d "$7" "$SOUNDS_STATE"; fi
    STOPPING=$3 SOUNDS_ON=$4
    after_the_server 139 "$5" > /dev/null
    check "$1" "$2" "$(cat "$SOUNDS_STATE" 2>/dev/null || echo none)"
}
after "a fall right after a start leaves them out" left-out no yes 5 none now
after "and so within five minutes" left-out no yes 299 none now
after "a later one is only remembered" fell no yes 300 none now
after "a second one the same evening leaves them out" left-out no yes 3600 fell "2 hours ago"
after "a second one another day does not" fell no yes 90000 fell "7 hours ago"
after "a fall without the sounds changes nothing" left-out-told no no 5 left-out-told now
after "nor does one when they are off" none no no 5 none now
after "a stop asked for forgets the falls" none yes yes 5 fell now
after "and brings the sounds back" none yes no 9000 left-out-told "3 days ago"

# The settings' merge
SETTINGS=/repo/quake-sounds/QuakeSounds.json
FILE=$(mktemp -d)/new/QuakeSounds.json
merge() { python3 /repo/quake-sounds/merge-settings.py "$SETTINGS" "$FILE" > /dev/null; }
data() { python3 -c 'import json, sys; print(json.dumps(json.load(open(sys.argv[1]))["data"]))' "$FILE"; }
merge
check "no file yet: ours" '{"player_muted": [], "player_languages": {}}' "$(data)"
# With the mark some editors put first, a sound that is not ours, and a Steam ID of 17 digits
printf '\xef\xbb\xbf{"data": {"player_muted": [76561198000000001], "player_languages": {"76561198000000001": "it"}}, "sounds": {"5": {"_sound": "x"}}}' > "$FILE"
merge
check "the players' choices stay, to the last digit" '{"player_muted": [76561198000000001], "player_languages": {"76561198000000001": "it"}}' "$(data)"
check "the sounds are ours" 0 "$(grep -c '"5"' "$FILE")"
for broken in '{"data": [' '[]' ''; do
    rm -f "$FILE.unreadable"
    printf '%s' "$broken" > "$FILE"
    merge
    check "'$broken' is put aside" "$broken" "$(cat "$FILE.unreadable")"
    check "and ours take its place" '{"player_muted": [], "player_languages": {}}' "$(data)"
done
echo '{"data": {"player_muted": "x", "player_languages": null}}' > "$FILE"
merge
check "a choice of the wrong type is passed over" '{"player_muted": [], "player_languages": {}}' "$(data)"
echo '{"data": {"player_muted": ["76561198000000001", 76561198000000002, true, 765611980000000020000000], "player_languages": {"x": "it", "": "it", "-5": "it", "765611980000000020000000": "fr", "18446744073709551616": "fr", "\u0667\u0666": "fr", "76561198000000002": 5, "76561198000000003": "de"}, "more": 1}}' > "$FILE"
merge
check "and so is one among others" '{"player_muted": [76561198000000002], "player_languages": {"76561198000000003": "de"}}' "$(data)"

exit $failed
