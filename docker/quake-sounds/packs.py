#!/usr/bin/env python3
"""Leaves out of MultiAddonManager's settings the Workshop items that cannot be had.

When the server cannot download an item of mm_extra_addons, MultiAddonManager loads the map again, and on a Workshop map it
then tries and fails again, without end (seen on 2027-01-01 with an item Steam had not approved yet). So such an item stays
only when the server has it already, or when SteamCMD can download it. An item of mm_client_extra_addons, which only the
players download, stays when SteamCMD can. Without an item its sounds or pictures are missing, and no more.

SteamCMD downloads it as a stranger does, without an account. Steam's public item details would be quicker to ask, but they
say "not found" of an unlisted item, as of one that is not there.

usage: packs.py <multiaddonmanager.cfg> <the game's steamapps/workshop folder> <steamcmd.sh>
"""
import os
import re
import subprocess
import sys
import tempfile

SETTING = re.compile(r'^([ \t]*(mm_extra_addons|mm_client_extra_addons)[ \t]+)"([^"]*)"', re.M)
TRIES = 2
LONGEST = os.environ.get("PACKS_TIMEOUT", "90")


def items(value):
    return [i.strip() for i in value.split(",") if i.strip()]


def installed(workshop):
    """The items that Steam's own list in the game's folder has as installed, and whose files are there"""
    try:
        with open(os.path.join(workshop, "appworkshop_730.acf"), encoding="utf-8", errors="replace") as f:
            section = re.search(r'"WorkshopItemsInstalled"\s*\{((?:[^{}]|\{[^{}]*\})*)\}', f.read())
    except OSError:
        return set()
    ids = re.findall(r'"(\d+)"\s*\{', section.group(1)) if section else []
    return {i for i in ids if os.path.isdir(os.path.join(workshop, "content", "730", i))}


def downloadable(ids, steamcmd):
    """The items SteamCMD can download, into a folder that goes at once. What fails is tried once more"""
    had = set()
    for _ in range(TRIES):
        left = [i for i in ids if i not in had]
        if not left:
            break
        with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as folder:
            # timeout ends all of it, what its script has started too
            command = ["timeout", "-k", "5", LONGEST, steamcmd, "+force_install_dir", folder, "+login", "anonymous"]
            for i in left:
                command += ["+workshop_download_item", "730", i]
            try:
                run = subprocess.run(command + ["+quit"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
                said = run.stdout.decode("utf-8", "replace")
            except OSError as error:
                print(f"WARNING: SteamCMD could not be asked for the Workshop items ({error})")
                break
        had |= set(re.findall(r"Success\. Downloaded item (\d+) ", said))
    return had


if __name__ == "__main__":
    settings, workshop, steamcmd = sys.argv[1:]
    with open(settings, encoding="utf-8") as f:
        text = f.read()
    here = installed(workshop)
    asked = {i for _, name, value in SETTING.findall(text) for i in items(value) if name != "mm_extra_addons" or i not in here}
    to_be_had = downloadable(sorted(asked), steamcmd) if asked else set()

    def kept(match):
        start, name, value = match.groups()
        good = to_be_had | here if name == "mm_extra_addons" else to_be_had
        for i in items(value):
            if i not in good:
                print(f"WARNING: the Workshop item {i} is left out of {name}: it cannot be downloaded")
        return f'{start}"{",".join(i for i in items(value) if i in good)}"'

    text = SETTING.sub(kept, text)
    with open(settings, "w", encoding="utf-8") as f:
        f.write(text)
