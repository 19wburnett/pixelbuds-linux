#!/usr/bin/env python3
"""Print the newest Pixel Buds battery state as a small, validated JSON object.

The phone reads case battery from the Maestro runtime-info stream, not from
the Fast Pair battery message. pbpctrl speaks that protocol, so it is the
primary source here. pbwatch's state file is used as a fallback for left/right
when pbpctrl is unavailable.

A component reported as "not present" (bud in the case, case with no bud in
it) keeps its last known level, the way the phone app does.
"""

import glob
import json
import os
import re
import shutil
import subprocess
import sys
import time

MAX_FILE = 64 * 1024
CACHE_NAME = "pixelbuds-last.json"
WEAR_NAME = "pixelbuds-wear.json"
WEAR_MAX_AGE = 30
PBPCTRL_ARGS = ["show", "battery"]
LINE = re.compile(r"^(case|left bud|right bud):\s+(\d{1,3})%\s+\((charging|not charging|unknown)\)\s*$")
KEYS = {"case": "case", "left bud": "left", "right bud": "right"}


def bud_mac():
    value = os.environ.get("PIXELBUDS_MAC")
    if value:
        return value
    base = os.path.expanduser("~/.config/pixelbuds-wear")
    for name in ("config.json", "behavior.json"):
        try:
            with open(os.path.join(base, name), "r", encoding="utf-8") as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            continue
        mac = data.get("mac") if isinstance(data, dict) else None
        if isinstance(mac, str) and mac:
            return mac
    return None


def pct(value):
    if isinstance(value, bool) or not isinstance(value, int):
        return None
    return value if 0 <= value <= 100 else None


def daemon_running(runtime):
    return os.path.exists(os.path.join(runtime, "pixelbuds-wear.sock"))


def load_cache(runtime):
    path = os.path.join(runtime, CACHE_NAME)
    try:
        if os.path.getsize(path) > 8192:
            return {}
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def save_cache(runtime, cache):
    path = os.path.join(runtime, CACHE_NAME)
    tmp = path + ".tmp"
    try:
        with open(tmp, "w", encoding="utf-8") as handle:
            json.dump(cache, handle, separators=(",", ":"))
        os.replace(tmp, path)
    except OSError:
        pass


def from_pbpctrl(runtime):
    """Return (levels, charging, name) from pbpctrl, or None on failure."""
    binary = shutil.which("pbpctrl")
    if not binary:
        return None
    mac = bud_mac()
    args = [binary] + (["--device", mac] if mac else []) + PBPCTRL_ARGS
    try:
        result = subprocess.run(
            ["/usr/bin/timeout", "6"] + args,
            capture_output=True, text=True, timeout=8,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    if result.returncode != 0:
        return None

    levels, charging = {}, {}
    for line in result.stdout.splitlines():
        match = LINE.match(line)
        if not match:
            continue
        key = KEYS[match.group(1)]
        level = pct(int(match.group(2)))
        if level is None:
            continue
        levels[key] = level
        charging[key] = match.group(3) == "charging"
    if not levels:
        return None
    return levels, charging, "Pixel Buds Pro 2", True


def from_pbwatch(runtime):
    """Return (levels, charging, name) from pbwatch's newest state, or None."""
    candidates = glob.glob(os.path.join(runtime, "pbwatch", "state-*.json"))
    if not candidates:
        return None
    try:
        path = max(candidates, key=os.path.getmtime)
        if os.path.getsize(path) > MAX_FILE:
            return None
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict):
        return None

    name = data.get("device_name")
    if not isinstance(name, str):
        name = "Pixel Buds"
    levels, charging = {}, {}
    for key in ("left", "right", "case"):
        value = pct(data.get(key))
        if value is not None:
            levels[key] = value
            charging[key] = data.get(key + "_charging") is True
    return levels, charging, name[:64], data.get("event") != "disconnect"


def from_wear(runtime):
    """Return state published by the pixelbuds-wear daemon, or None.

    The daemon keeps the single Maestro connection open for wear detection, so
    pbpctrl cannot connect while it is running. Its state file also carries the
    battery and placement data from the same connection.
    """
    path = os.path.join(runtime, WEAR_NAME)
    try:
        if os.path.getsize(path) > MAX_FILE:
            return None
        if time.time() - os.path.getmtime(path) > WEAR_MAX_AGE:
            return None
        with open(path, "r", encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict):
        return None
    online = data.get("online") is True
    busy = data.get("channel_busy") is True
    if not online and not busy:
        return None

    levels, charging, in_case = {}, {}, {}
    for key in ("left", "right", "case"):
        value = pct(data.get(key))
        if value is not None:
            levels[key] = value
            charging[key] = data.get(key + "_charging") is True
        in_case[key] = data.get(key + "_in_case") is True
    in_case["case"] = False
    if not levels and online:
        return None

    name = data.get("device_name")
    if not isinstance(name, str):
        name = "Pixel Buds Pro 2"
    ear = {"left": data.get("left_in_ear"), "right": data.get("right_in_ear")}
    settings = data.get("settings") if isinstance(data.get("settings"), dict) else {}
    extras = {
        "software": data.get("software") if isinstance(data.get("software"), dict) else {},
        "hardware": data.get("hardware") if isinstance(data.get("hardware"), dict) else {},
        "history": data.get("history") if isinstance(data.get("history"), list) else [],
        "behavior": data.get("behavior") if isinstance(data.get("behavior"), dict) else {},
        "wellness": data.get("wellness") if isinstance(data.get("wellness"), dict) else {},
        "mac": data.get("mac") if isinstance(data.get("mac"), str) else "",
    }
    return levels, charging, name[:64], in_case, ear, settings, extras, online, busy


def main():
    runtime = os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}"
    wear = from_wear(runtime)
    if wear is not None:
        levels, charging, name, in_case, ear, settings, extras, online, busy = wear

        # Keep the last known levels while the channel is unavailable. The
        # case has no radio: a bud inside it is the only relay for its level
        # and charging state.
        cache = load_cache(runtime)
        for key in ("left", "right"):
            if levels.get(key) is None:
                remembered = pct(cache.get(key))
                if remembered is not None:
                    levels[key] = remembered
            else:
                cache[key] = levels[key]

        if levels.get("case") is None:
            remembered = pct(cache.get("case"))
            if remembered is not None:
                levels["case"] = remembered
                charging["case"] = cache.get("case_charging") is True
        else:
            cache["case"] = levels["case"]
            cache["case_charging"] = charging.get("case", False)
        save_cache(runtime, cache)

        case_stale = levels.get("case") is not None and not (
            in_case.get("left") or in_case.get("right")
        )
        if case_stale:
            charging["case"] = False

        result = {
            "left": levels.get("left", -1),
            "right": levels.get("right", -1),
            "case": levels.get("case", -1),
            "leftCharging": charging.get("left", False),
            "rightCharging": charging.get("right", False),
            "caseCharging": charging.get("case", False),
            "leftInCase": in_case.get("left", False),
            "rightInCase": in_case.get("right", False),
            "caseInCase": False,
            "caseStale": case_stale,
            "leftInEar": ear.get("left"),
            "rightInEar": ear.get("right"),
            "settings": settings,
            "software": extras["software"],
            "hardware": extras["hardware"],
            "history": extras["history"],
            "behavior": extras["behavior"],
            "wellness": extras["wellness"],
            "mac": extras["mac"],
            "daemon": daemon_running(runtime),
            "online": online,
            "channelBusy": busy,
            "name": name,
        }
        print(json.dumps(result, separators=(",", ":")))
        return 0

    source = from_pbpctrl(runtime) or from_pbwatch(runtime)
    cache = load_cache(runtime)
    if source is None:
        # No source available right now (e.g. buds not connected).
        # Report from cache if we have remembered values, otherwise show
        # "unknown" for every slot with online=false.
        levels, charging = {}, {}
        for key in ("left", "right", "case"):
            remembered = pct(cache.get(key))
            if remembered is not None:
                levels[key] = remembered
        result = {
            "left": levels.get("left", -1),
            "right": levels.get("right", -1),
            "case": levels.get("case", -1),
            "leftCharging": charging.get("left", False),
            "rightCharging": charging.get("right", False),
            "caseCharging": charging.get("case", False),
            "leftInCase": False,
            "rightInCase": False,
            "caseInCase": False,
            "mac": bud_mac() or "",
            "daemon": daemon_running(runtime),
            "online": False,
            "name": "Pixel Buds Pro 2",
        }
        print(json.dumps(result, separators=(",", ":")))
        return 0
    reported, charging, name, online = source

    cache = load_cache(runtime)
    levels, in_case = {}, {}
    for key in ("left", "right", "case"):
        current = reported.get(key)
        if current is None:
            remembered = pct(cache.get(key))
            levels[key] = remembered if remembered is not None else -1
            in_case[key] = True
        else:
            levels[key] = current
            cache[key] = current
            in_case[key] = False
    # "In case" only makes sense for the two buds, not the case itself.
    in_case["case"] = False
    save_cache(runtime, cache)

    result = {
        "left": levels["left"],
        "right": levels["right"],
        "case": levels["case"],
        "leftCharging": charging.get("left", False),
        "rightCharging": charging.get("right", False),
        "caseCharging": charging.get("case", False),
        "leftInCase": in_case["left"],
        "rightInCase": in_case["right"],
        "caseInCase": in_case["case"],
        "mac": bud_mac() or "",
        "daemon": daemon_running(runtime),
        "online": online,
        "name": name,
    }
    print(json.dumps(result, separators=(",", ":")))
    return 0


if __name__ == "__main__":
    sys.exit(main())
