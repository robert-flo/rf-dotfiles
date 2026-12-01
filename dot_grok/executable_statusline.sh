#!/usr/bin/env python3
"""Status line: session context plus remaining plan quota and Grok Bot quota.

Plan quota comes from Cursor DashboardService (Pro is monthly on this account).
Grok Bot quota comes from GetGrokBotUsageBreakdown (weekly limit, in ppm).
Network runs when the cache is missing or older than five minutes, which covers
a refresh_interval tick and the first paint. Later state ticks read the cache.
"""

import json
import os
import sqlite3
import sys
import time
import urllib.error
import urllib.request

HOME = os.path.expanduser("~")
CACHE = os.path.join(HOME, ".grok", "statusline-quota.json")
DB = os.path.join(
    HOME, ".config", "Cursor", "User", "globalStorage", "state.vscdb"
)
API = "https://api2.cursor.sh"
CACHE_TTL = 300
LOW = 15


def ellipsize(text, limit):
    if len(text) <= limit:
        return text
    if limit <= 1:
        return "…"
    return text[: limit - 1] + "…"


def basename(path):
    trimmed = (path or "").rstrip("/")
    if not trimmed:
        return ""
    return trimmed.rsplit("/", 1)[-1]


def read_cache():
    try:
        with open(CACHE, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) else None


def write_cache(payload):
    tmp = CACHE + ".tmp"
    try:
        with open(tmp, "w", encoding="utf-8") as handle:
            json.dump(payload, handle)
        os.chmod(tmp, 0o600)
        os.replace(tmp, CACHE)
    except OSError:
        return


def access_token():
    try:
        db = sqlite3.connect(f"file:{DB}?mode=ro", uri=True)
        row = db.execute(
            "SELECT value FROM ItemTable WHERE key = 'cursorAuth/accessToken'"
        ).fetchone()
    except sqlite3.Error:
        return None
    if not row or not isinstance(row[0], str) or not row[0]:
        return None
    return row[0]


def post(token, method):
    request = urllib.request.Request(
        API + "/aiserver.v1.DashboardService/" + method,
        data=b"{}",
        headers={
            "Authorization": "Bearer " + token,
            "Content-Type": "application/json",
            "Connect-Protocol-Version": "1",
        },
        method="POST",
    )
    with urllib.request.urlopen(request, timeout=4) as response:
        return json.loads(response.read().decode("utf-8"))


def left_from_used(used):
    if not isinstance(used, (int, float)):
        return None
    return max(0.0, min(100.0, 100.0 - float(used)))


def as_ms(value):
    if isinstance(value, str) and value.isdigit():
        value = int(value)
    if not isinstance(value, (int, float)):
        return None
    value = int(value)
    if value < 10_000_000_000:
        value *= 1000
    return value


def fetch_quota():
    token = access_token()
    if not token:
        return None
    try:
        usage = post(token, "GetCurrentPeriodUsage")
        plan = post(token, "GetPlanInfo")
        bot = post(token, "GetGrokBotUsageBreakdown")
    except (OSError, urllib.error.URLError, ValueError, TimeoutError, json.JSONDecodeError):
        return None
    if not isinstance(usage, dict):
        return None

    plan_usage = usage.get("planUsage") if isinstance(usage.get("planUsage"), dict) else {}
    info = {}
    if isinstance(plan, dict) and isinstance(plan.get("planInfo"), dict):
        info = plan["planInfo"]
    period = info.get("includedUsagePeriod") or ""
    period_label = "week" if "WEEKLY" in period else "month" if "MONTHLY" in period else "period"

    payload = {
        "fetched_at": int(time.time()),
        "plan": {
            "name": info.get("planName") or "plan",
            "period": period_label,
            "auto_left": left_from_used(plan_usage.get("autoPercentUsed")),
            "api_left": left_from_used(plan_usage.get("apiPercentUsed")),
            "total_left": left_from_used(plan_usage.get("totalPercentUsed")),
            "reset_ms": as_ms(info.get("billingCycleEnd") or usage.get("billingCycleEnd")),
            "limit_cents": plan_usage.get("limit"),
            "included_spend": plan_usage.get("includedSpend"),
            "hit_limit": usage.get("displayMessage") == "You've hit your usage limit",
        },
        "bot": bot_quota(bot),
    }
    write_cache(payload)
    return payload


def bot_quota(body):
    if not isinstance(body, dict):
        return None
    if isinstance(body.get("weeklyLimitPpm"), dict):
        return ppm_quota(body["weeklyLimitPpm"], "week")
    if isinstance(body.get("billingCyclePpm"), dict):
        return ppm_quota(body["billingCyclePpm"], "cycle")
    billed = body.get("billedCents")
    if isinstance(billed, dict):
        cents = 0
        for row in billed.get("bySource") or []:
            if isinstance(row, dict) and isinstance(row.get("cents"), (int, float)):
                cents += int(row["cents"])
        return {
            "kind": "cents",
            "spent_cents": cents,
            "left": None,
            "reset_ms": as_ms(billed.get("periodEndMs")),
        }
    return None


def ppm_quota(block, kind):
    used = 0
    for row in block.get("bySource") or []:
        if isinstance(row, dict) and isinstance(row.get("ppm"), (int, float)):
            used += int(row["ppm"])
    # 1_000_000 ppm is the whole limit, so percent is ppm / 10_000.
    used_pct = max(0.0, min(100.0, used / 10_000))
    return {
        "kind": kind,
        "used_ppm": used,
        "left": max(0.0, 100.0 - used_pct),
        "reset_ms": as_ms(block.get("periodEndMs")),
    }


def load_quota(trigger):
    cached = read_cache()
    fresh = (
        isinstance(cached, dict)
        and isinstance(cached.get("fetched_at"), int)
        and int(time.time()) - cached["fetched_at"] < CACHE_TTL
        and isinstance(cached.get("plan"), dict)
    )
    if trigger == "refresh_interval" or not fresh:
        fetched = fetch_quota()
        if fetched is not None:
            return fetched
    return cached


def fmt_pct(left):
    if not isinstance(left, (int, float)):
        return "?"
    if left <= 0:
        return "0%"
    if left < 10:
        return f"{left:.1f}%"
    return f"{round(left)}%"


def paint(text, left):
    if not isinstance(left, (int, float)):
        return text
    if left <= LOW:
        color = "31"
    elif left <= 40:
        color = "33"
    else:
        color = "32"
    return f"\033[{color}m{text}\033[0m"


MONTHS = "ene feb mar abr may jun jul ago sep oct nov dic".split()
WEEKDAYS = "lun mar mié jue vie sáb dom".split()


def ymd(moment):
    return (moment.tm_year, moment.tm_mon, moment.tm_mday)


def reset_label(ms, now=None):
    """Short local reset: hoy/mañana with the hour, otherwise weekday and date."""
    if not isinstance(ms, int):
        return None
    when = time.localtime(ms / 1000)
    clock = time.localtime() if now is None else time.localtime(now)
    noon = time.mktime((clock.tm_year, clock.tm_mon, clock.tm_mday, 12, 0, 0, 0, 0, -1))
    tomorrow = time.localtime(noon + 86400)
    hm = f"{when.tm_hour:02d}:{when.tm_min:02d}"
    if ymd(when) == ymd(clock):
        return f"hoy {hm}"
    if ymd(when) == ymd(tomorrow):
        return f"mañana {hm}"
    return f"{WEEKDAYS[when.tm_wday]} {when.tm_mday} {MONTHS[when.tm_mon - 1]} {hm}"


def with_reset(text, ms):
    label = reset_label(ms)
    if not label:
        return text
    return f"{text} · {label}"


def quota_segment(quota):
    plan = quota.get("plan") if isinstance(quota, dict) else None
    bot = quota.get("bot") if isinstance(quota, dict) else None
    parts = []
    if isinstance(plan, dict):
        auto = plan.get("auto_left")
        api = plan.get("api_left")
        total = plan.get("total_left")
        levels = [n for n in (auto, total) if isinstance(n, (int, float))]
        tight = min(levels) if levels else None
        marker = "poca " if isinstance(tight, (int, float)) and tight <= LOW else ""
        parts.append(
            paint(
                with_reset(
                    f"{marker}auto {fmt_pct(auto)} api {fmt_pct(api)} total {fmt_pct(total)}",
                    plan.get("reset_ms"),
                ),
                tight,
            )
        )
    if isinstance(bot, dict):
        if bot.get("kind") == "cents":
            cents = bot.get("spent_cents") or 0
            parts.append(with_reset(f"bot ${cents / 100:.0f}", bot.get("reset_ms")))
        else:
            label = "bot" if bot.get("kind") == "week" else "bot ciclo"
            parts.append(
                paint(
                    with_reset(f"{label} {fmt_pct(bot.get('left'))}", bot.get("reset_ms")),
                    bot.get("left"),
                )
            )
    return " │ ".join(parts)


def local_when(ms):
    if not isinstance(ms, int):
        return "desconocido"
    when = time.localtime(ms / 1000)
    hm = f"{when.tm_hour:02d}:{when.tm_min:02d}"
    short = reset_label(ms)
    if short and short.startswith(("hoy", "mañana")):
        return short
    return f"{WEEKDAYS[when.tm_wday]} {when.tm_mday} {MONTHS[when.tm_mon - 1]} {when.tm_year} {hm}"


def report(quota):
    plan = (quota or {}).get("plan") or {}
    bot = (quota or {}).get("bot") or {}
    period = {"week": "semanal", "month": "mensual"}.get(plan.get("period"), plan.get("period") or "?")
    print(f"Plan {plan.get('name', '?')} · cuota {period}")
    limit = plan.get("limit_cents")
    spent = plan.get("included_spend")
    if isinstance(limit, (int, float)) and isinstance(spent, (int, float)):
        print(f"Incluido: ${spent / 100:.0f} de ${limit / 100:.0f}")
    print(f"Auto (Grok, Composer): {fmt_pct(plan.get('auto_left'))} libre")
    print(f"API (modelos con nombre): {fmt_pct(plan.get('api_left'))} libre")
    print(f"Total incluido: {fmt_pct(plan.get('total_left'))} libre")
    print(f"Reinicio del plan: {local_when(plan.get('reset_ms'))}")
    print()
    kind = bot.get("kind")
    if kind == "cents":
        print(f"Grok Bot: ${(bot.get('spent_cents') or 0) / 100:.2f} facturados, sin tope en la respuesta")
    elif kind:
        label = "semanal" if kind == "week" else "del ciclo"
        print(f"Grok Bot · cuota {label}")
        print(f"Libre: {fmt_pct(bot.get('left'))} ({bot.get('used_ppm', 0)} ppm usados)")
        print(f"Reinicio de Grok Bot: {local_when(bot.get('reset_ms'))}")
    else:
        print("Grok Bot: sin datos")
    print()
    auto = plan.get("auto_left")
    if isinstance(auto, (int, float)) and auto <= LOW:
        print("Poca cuota Auto. No arranques una tarea larga en este plan.")
    else:
        print("La cuota Auto alcanza para una tarea demandante.")
    bot_left = bot.get("left")
    if isinstance(bot_left, (int, float)) and bot_left <= LOW:
        print("Poca cuota de Grok Bot.")
    elif isinstance(bot_left, (int, float)):
        print("Grok Bot todavía tiene margen.")


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--report":
        quota = load_quota("refresh_interval")
        if not quota:
            print("No pude leer la cuota.", file=sys.stderr)
            return 1
        report(quota)
        return 0

    try:
        data = json.load(sys.stdin)
    except (json.JSONDecodeError, ValueError):
        data = {}
    if not isinstance(data, dict):
        data = {}

    workspace = data.get("workspace") if isinstance(data.get("workspace"), dict) else {}
    window = data.get("context_window") if isinstance(data.get("context_window"), dict) else {}
    model = data.get("model") if isinstance(data.get("model"), dict) else {}

    parts = []
    directory = basename(data.get("cwd") or workspace.get("current_dir") or "")
    if directory:
        parts.append(ellipsize(directory, 40))
    branch = workspace.get("branch")
    if isinstance(branch, str) and branch:
        parts.append(ellipsize(branch, 40))
    name = model.get("display_name")
    if isinstance(name, str) and name:
        parts.append(ellipsize(name, 30))
    used = window.get("used_percentage")
    if isinstance(used, int):
        parts.append(f"{used}% ctx")

    quota = load_quota(data.get("trigger"))
    segment = quota_segment(quota) if quota else None
    if segment:
        parts.append(segment)
    if parts:
        print(" │ ".join(parts))
    return 0


if __name__ == "__main__":
    sys.exit(main())
