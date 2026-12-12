"""Native single-user port of eidolon/reach_outs.py (AGPL-3.0-only).

Timing constants and night/morning helpers below are copied from d952a117.
The server's user/affinity/database dependencies are supplied by the native app.
One sampled place belongs to one contact; polling never redraws it.
"""
from datetime import datetime, time, timedelta
from zoneinfo import ZoneInfo

TICK = timedelta(minutes=1)
WINDOW = timedelta(days=7)
INTERVALS = {
    "intimate": (timedelta(hours=3), timedelta(hours=6)),
    "close": (timedelta(hours=8), timedelta(hours=16)),
    "trust": (timedelta(hours=20), timedelta(hours=36)),
}
PLACES = 1000
NIGHT = (time(22), time(8))
MORNING = timedelta(hours=2)


def _at_night(at: datetime, zone: ZoneInfo) -> bool:
    local = at.astimezone(zone).time()
    return local >= NIGHT[0] or local < NIGHT[1]


def _morning_after(at: datetime, zone: ZoneInfo) -> datetime:
    """When the night `at` is in ends."""
    local = at.astimezone(zone)
    day = local.date() if local.time() < NIGHT[1] else local.date() + timedelta(days=1)
    return datetime.combine(day, NIGHT[1], zone)


def due_at(contact: float, tier: str, place: float, morning: float, zone: str) -> float:
    tz = ZoneInfo(zone)
    low, high = INTERVALS[tier]
    due = datetime.fromtimestamp(contact, tz) + low + (high - low) * place
    if _at_night(due, tz):
        due = _morning_after(due, tz) + MORNING * morning
    return due.timestamp()


def assess(request: dict) -> dict:
    """Same gates as ReachOuts._due/_within_the_day, with native persisted state.

    Resampling after a missed launch/failure and persisting the resulting due time
    belong to the caller, as in the server's _put_off.
    """
    now, contact = request["now"], request["contact"]
    tz = ZoneInfo(request["zone"])
    local = datetime.fromtimestamp(now, tz)
    due = request.get("due") or due_at(contact, request["tier"], request["place"], request["morning"], request["zone"])
    if not request.get("enabled") or not contact or now - contact > WINDOW.total_seconds():
        return {"ready": False, "due": due}
    if request.get("reached", 0) >= contact or request.get("busy"):
        return {"ready": False, "due": due}
    if due <= now and _at_night(local, tz):
        due = (_morning_after(local, tz) + MORNING * request["morning"]).timestamp()
    if request.get("todayCount", 0) >= request.get("perDay", 3):
        tomorrow = datetime.combine(local.date() + timedelta(days=1), NIGHT[1], tz)
        due = (tomorrow + MORNING * request["morning"]).timestamp()
    # Missed before this process started: do not deliver a backlog on launch.
    if due < request.get("started", 0):
        due = due_at(now, request["tier"], request["place"], request["morning"], request["zone"])
    return {"ready": now >= due, "due": due}
