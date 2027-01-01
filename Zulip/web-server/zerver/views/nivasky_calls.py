"""Authenticated, transient call signaling. Audio and video never pass through this server."""
import base64
import hashlib
import hmac
import json
import secrets
import time
from functools import cache

from django.conf import settings
from django.http import HttpRequest, HttpResponse
from django.core.exceptions import ValidationError
from django.db.models import Q
from pydantic import Json

from zerver.actions.message_send import (
    check_can_send_direct_message, check_sender_can_access_recipients, recipient_for_user_profiles,
)
from zerver.actions.streams import get_subscriber_ids
from zerver.lib.exceptions import JsonableError
from zerver.lib.redis_utils import get_redis_client
from zerver.lib.response import json_success
from zerver.lib.streams import access_stream_by_id, access_stream_for_send_message
from zerver.lib.typed_endpoint import typed_endpoint
from zerver.models import MutedUser, Recipient, Subscription, UserMessage, UserProfile

redis_client = cache(get_redis_client)
LIMIT = 6
RING = 35
LEASE = 25
TURN_CREDENTIAL_LIFETIME = 12 * 60 * 60


def get_ice_servers(user_id: int, now: int) -> list[dict[str, object]]:
    servers: list[dict[str, object]] = []
    if settings.CALL_STUN_URLS:
        servers.append({"urls": settings.CALL_STUN_URLS})
    if settings.CALL_TURN_URLS and settings.CALL_TURN_SECRET:
        # The expiring credentials defined by coturn's use-auth-secret option.
        username = f"{now + TURN_CREDENTIAL_LIFETIME}:{user_id}"
        digest = hmac.new(
            settings.CALL_TURN_SECRET.encode(), username.encode(), hashlib.sha1
        ).digest()
        servers.append(
            {
                "urls": settings.CALL_TURN_URLS,
                "username": username,
                "credential": base64.b64encode(digest).decode(),
            }
        )
    return servers


def audience(user, data):
    active = UserProfile.objects.filter(realm=user.realm, is_active=True, is_bot=False)
    if type(data.get("channel")) is int:
        stream, sub = access_stream_by_id(user, data["channel"])
        if stream.is_broadcast:
            raise JsonableError("Calls are unavailable in one-way channels.")
        access_stream_for_send_message(user, stream, None)
        ids = set(get_subscriber_ids(stream, user))
        if user.id not in ids:
            raise JsonableError("Join the group first.")
        muted = Subscription.objects.filter(recipient_id=stream.recipient_id, is_muted=True)
        peers = list(active.filter(id__in=ids).exclude(id=user.id)
                     .exclude(id__in=muted.values("user_profile_id"))[:LIMIT])
        title = stream.name
    else:
        ids = data.get("users")
        if not isinstance(ids, list) or len(ids) > LIMIT or not all(type(i) is int for i in ids):
            raise JsonableError("Invalid recipients.")
        ids = set(ids) - {user.id}
        peers = list(active.filter(id__in=ids))
        if len(peers) != len(ids) or not peers:
            raise JsonableError("Choose another active member.")
        check_sender_can_access_recipients(user, peers)
        try:
            recipient = recipient_for_user_profiles(peers, None, user, forged=False)
        except ValidationError as e:
            raise JsonableError("Invalid recipients.") from e
        check_can_send_direct_message(user.realm, user, peers, recipient)
        title = ""
    if len(peers) >= LIMIT:
        raise JsonableError("Calls support up to six people including you.")
    blocked = set(MutedUser.objects.filter(muted_user=user).values_list("user_profile_id", flat=True))
    return title, [p for p in peers if p.id not in blocked]


def alerts(user, after):
    rows = UserMessage.objects.filter(user_profile=user).order_by("-message_id")
    if after < 0:
        return {"cursor": rows.values_list("message_id", flat=True).first() or 0, "alerts": []}
    batch = list(rows.filter(message_id__gt=after).order_by("message_id").values_list(
        "message_id", "message__sender_id", "message__sender__full_name",
        "message__recipient__type", "message__recipient_id", "flags")[:50])
    notes = []
    if batch:
        ignored = set(MutedUser.objects.filter(user_profile=user).values_list("muted_user_id", flat=True))
        groups = set(Subscription.objects.filter(user_profile=user, active=True, is_muted=False)
                     .exclude(push_notifications=False).values_list("recipient_id", flat=True))
        for mid, sender, name, kind, recipient, flags in batch:
            if sender == user.id or sender in ignored or int(flags) & int(UserMessage.flags.read):
                continue
            if kind == Recipient.STREAM and recipient not in groups:
                continue
            notes.append({"id": mid, "name": name})
    return {"cursor": batch[-1][0] if batch else after, "alerts": notes}


def handle(user, data):
    db = redis_client()
    prefix = f"nvcall:{user.realm_id}:"
    uid = str(user.id)
    user_key = prefix + "user:" + uid
    op = data.get("op")
    now = int(time.time())
    device = data.get("device")
    if not isinstance(device, str) or not 8 <= len(device) <= 80:
        raise JsonableError("Invalid device.")
    if op == "sync":
        result = {}
        if type(data.get("after")) is int:
            result.update(alerts(user, data["after"]))
        cid = db.get(user_key)
        if cid:
            raw = db.get(prefix + cid.decode())
            if raw:
                room = json.loads(raw)
                if (uid in room["invited"] and room["until"] > now
                        and room["owner"] in room["joined"]):
                    result["incoming"] = {k: room[k] for k in ("id", "video", "name", "title")}
                    result["incoming"]["remaining"] = room["until"] - now
        return result

    if op == "start":
        if db.get(user_key) or not db.set(user_key + ":pace", "1", nx=True, ex=5):
            raise JsonableError("Already ringing or busy. Try again shortly.")
        title, peers = audience(user, data)
        cid = secrets.token_hex(16)
    else:
        cid = data.get("id")
        if not isinstance(cid, str) or len(cid) != 32 or not cid.isalnum():
            raise JsonableError("Invalid call.")
    key = prefix + cid
    with db.lock(key + ":lock", timeout=5, blocking_timeout=2):
        if op == "start":
            if not db.set(user_key, cid, ex=RING, nx=True):
                raise JsonableError("Already in a call.")
            invited = [str(p.id) for p in peers if db.set(prefix + "user:" + str(p.id), cid, ex=RING, nx=True)]
            if not invited:
                db.delete(user_key)
                raise JsonableError("No available participants.")
            room = dict(id=cid, video=data.get("video") is True, name=user.full_name, title=title,
                        owner=uid, until=now+RING, invited=invited, joined={}, signals={})
        else:
            raw = db.get(key)
            if not raw or db.get(user_key) != cid.encode():
                return {"ended": True}
            room = json.loads(raw)
        joined = room["joined"]
        invited = room["invited"]

        def release(member):
            slot = prefix + "user:" + member
            if db.get(slot) == cid.encode():
                db.delete(slot)
            joined.pop(member, None)
            if member in invited:
                invited.remove(member)
            room["signals"].pop(member, None)

        for member in list(joined):
            if joined[member]["seen"] + LEASE < now:
                release(member)
        if now >= room["until"]:
            for member in list(invited):
                release(member)
        if op == "start" or (op == "answer" and uid in invited):
            if uid in invited:
                invited.remove(uid)
            joined[uid] = dict(device=device, name=user.full_name, seen=now)
        elif op == "decline" and uid in invited:
            release(uid)
        elif uid not in joined or joined[uid]["device"] != device:
            return {"ended": True}
        elif op == "leave":
            release(uid)
        elif op == "signal":
            peer, desc = data.get("peer"), data.get("description")
            if (not isinstance(peer, str) or peer not in joined or peer == uid
                    or not isinstance(desc, dict) or desc.get("type") not in ("offer","answer")
                    or not isinstance(desc.get("sdp"), str) or len(desc["sdp"]) > 64000):
                raise JsonableError("Invalid signal.")
            room["signals"].setdefault(peer, {})[uid] = dict(type=desc["type"], sdp=desc["sdp"])
        elif op != "poll":
            raise JsonableError("Unknown call action.")
        if not joined or (len(joined) == 1 and (not invited or room["owner"] not in joined)):
            for member in list(joined) + list(invited):
                release(member)
            db.delete(key)
            return {"ended": True}
        if uid in joined:
            joined[uid]["seen"] = now
            db.expire(user_key, max(LEASE, room["until"]-now))
        db.set(key, json.dumps(room), ex=max(LEASE, room["until"]-now)+2)
        return dict(id=cid, me=uid, video=room["video"], title=room["title"],
                    peers={k:v["name"] for k,v in joined.items() if k != uid},
                    signals=room["signals"].get(uid, {}), ended=uid not in joined,
                    ice_servers=get_ice_servers(user.id, now))


@typed_endpoint
def calls(request: HttpRequest, user_profile: UserProfile, *, payload: Json[dict[str, object]]) -> HttpResponse:
    if user_profile.is_bot:
        raise JsonableError("A member account is required.")
    return json_success(request, data=handle(user_profile, payload))
