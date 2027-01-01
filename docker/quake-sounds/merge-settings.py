"""Puts our settings of the Quake sounds in place and keeps what the players chose.

    merge-settings.py <our settings> <the plugin's file>

The plugin saves who turned the sounds off (!qs) in the same file as its settings, under "data". That part is taken from
the file already there; everything else is ours. A file that cannot be read is put aside as <file>.unreadable.
Python and not jq: a Steam ID has more digits than jq 1.6 keeps.
"""
import json
import os
import re
import sys


def is_steam_id(digits):
    """What the plugin can read as one: a whole number of 64 bits, in plain digits"""
    return re.fullmatch("[1-9][0-9]{0,19}", digits) is not None and int(digits) < 2**64


ours, theirs = sys.argv[1:3]
with open(ours, encoding="utf-8-sig") as file:
    settings = json.load(file)
try:
    with open(theirs, encoding="utf-8-sig") as file:
        data = json.load(file).get("data") or {}
    # Only what the plugin itself writes: anything else would keep it from loading, at every start
    muted, languages = data.get("player_muted"), data.get("player_languages")
    if isinstance(muted, list):
        settings["data"]["player_muted"] = [player for player in muted if type(player) is int and is_steam_id(str(player))]
    if isinstance(languages, dict):
        settings["data"]["player_languages"] = {
            player: language for player, language in languages.items() if is_steam_id(player) and isinstance(language, str)
        }
except FileNotFoundError:
    pass
except (ValueError, AttributeError, TypeError) as error:
    os.replace(theirs, theirs + ".unreadable")
    print(f"WARNING: {theirs} could not be read ({error}): the players' choices start again, the file is kept beside it")
os.makedirs(os.path.dirname(theirs), exist_ok=True)
with open(theirs + ".new", "w", encoding="utf-8") as file:
    json.dump(settings, file, ensure_ascii=False, indent=2)
os.replace(theirs + ".new", theirs)
print(f"Quake sounds: settings in place, {len(settings['data']['player_muted'])} player(s) have them off")
