#!/bin/bash
# Tests of the map group the vote for the next map goes by. In the image, from this folder's parent (docker/):
#   docker run --rm -v "$PWD:/repo:ro" --entrypoint bash ixigo/cs2-server /repo/test/map-group.test.sh
set -u
failed=0
check() { # what, expected, got
    if [ "$2" = "$3" ]; then echo "ok     $1"; else echo "FAILED $1: expected '$2', got '$3'"; failed=1; fi
}
DIR=$(mktemp -d)
make() { python3 /repo/map-group.py "$DIR/maps.json" "$DIR/modes.txt" 2>/dev/null; echo $?; }
names() { sed -n '/"maps"/,/}/p' "$DIR/modes.txt" | grep -o '"[^"]*" ""' | cut -d'"' -f2 | paste -sd,; }

echo '[{"tile": "cs_assault", "map": "cs_assault", "workshop_id": "1"}, {"tile": "Lost Coast", "map": "x", "workshop_id": "2"}, {"tile": "de_dust2", "map": "de_dust2"}]' > "$DIR/maps.json"
check "a list makes a group" 0 "$(make)"
check "of its names, in its order" "cs_assault,Lost Coast,de_dust2" "$(names)"
check "with as many brackets open as closed" "$(tr -cd '{' < "$DIR/modes.txt" | wc -c)" "$(tr -cd '}' < "$DIR/modes.txt" | wc -c)"
for bad in '[]' '{' '[{"tile": "a\"b"}]' '[{"tile": "A"}, {"tile": "a"}]' '[{"map": "x"}]'; do
    echo "$bad" > "$DIR/maps.json"
    check "$bad is refused" 1 "$(make)"
done
check "and the group before it stays" "cs_assault,Lost Coast,de_dust2" "$(names)"
check "the plugin in the image has a list that makes one" 0 "$(python3 /repo/map-group.py /opt/ixigo-plugin/maps.json "$DIR/modes.txt"; echo $?)"
exit $failed
