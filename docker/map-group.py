#!/usr/bin/env python3
"""The map group of the vote at the end of a match: gamemodes_server.txt from the list of maps that IxigoPlugin brings.

The game offers the maps of the group it is started with (README.md, "The vote for the next map"). It reads the file when it
starts. The plugin fills the vote by the maps' places in the group, so both go by the same list, in the same order.

usage: map-group.py <maps.json> <gamemodes_server.txt>
"""
import json
import os
import sys

GROUP = "mg_ixigo"


def group_file(maps):
    names = [m["tile"] for m in maps]
    if not names or any('"' in n or "\n" in n for n in names) or len({n.lower() for n in names}) < len(names):
        raise ValueError("no maps in the list, or a name that cannot be in a map group")
    lines = "\n".join(f'\t\t\t\t"{n}" ""' for n in names)
    return f'''"GameModes_Server.txt"
{{
	"gameTypes" {{ "classic" {{ "gameModes" {{ "competitive" {{ "mapgroupsMP" {{ "{GROUP}" "" }} }} }} }} }}
	"mapgroups"
	{{
		"{GROUP}"
		{{
			"name" "{GROUP}"
			"maps"
			{{
{lines}
			}}
		}}
	}}
}}
'''


if __name__ == "__main__":
    source, target = sys.argv[1:]
    with open(source, encoding="utf-8-sig") as f:
        text = group_file(json.load(f))
    with open(target + ".new", "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(target + ".new", target)
