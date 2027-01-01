import calendar
import secrets
import zoneinfo
from collections import defaultdict
from collections.abc import Collection
from datetime import datetime, timedelta, timezone
from urllib.parse import urlencode

import jwt
from django.conf import settings
from django.db.models import Q, QuerySet
from django.utils.timezone import now as timezone_now
from django.utils.translation import gettext as _

from zerver.lib.event_types import MeetingFields, MeetingInviteeFields
from zerver.lib.exceptions import JsonableError, ResourceNotFoundError
from zerver.lib.stream_subscription import (
    get_subscribed_stream_ids_for_user,
    get_user_ids_for_streams,
)
from zerver.lib.timestamp import datetime_to_timestamp
from zerver.lib.timezone import canonicalize_timezone
from zerver.models import Meeting, MeetingInvitee, UserProfile

# People can join this long before the start, which is also when the first
# reminder is sent.
OPENS_BEFORE_START = timedelta(minutes=10)
# Meetings run late, so people can still join, or rejoin, after the end.
CLOSES_AFTER_END = timedelta(minutes=60)

PAST_MEETINGS_SHOWN = timedelta(days=60)


def generate_room_name() -> str:
    # Lowercase, because call servers do not preserve the case of room names.
    return "nivasky" + secrets.token_hex(16)


def opens_at(meeting: Meeting) -> datetime:
    return meeting.start_time - OPENS_BEFORE_START


def closes_at(meeting: Meeting) -> datetime:
    return meeting.start_time + timedelta(minutes=meeting.duration_minutes) + CLOSES_AFTER_END


def is_finished(meeting: Meeting, now: datetime) -> bool:
    return meeting.status != Meeting.STATUS_SCHEDULED or now >= closes_at(meeting)


def get_next_action_time(meeting: Meeting, now: datetime) -> datetime | None:
    if meeting.status != Meeting.STATUS_SCHEDULED:
        return None
    if now < opens_at(meeting):
        return opens_at(meeting)
    if now < meeting.start_time:
        return meeting.start_time
    return None if meeting.repeat == Meeting.REPEAT_NEVER else closes_at(meeting)


def get_local_day(start_time: datetime, timezone_name: str) -> int:
    return start_time.astimezone(zoneinfo.ZoneInfo(canonicalize_timezone(timezone_name))).day


def get_next_occurrence(meeting: Meeting, after: datetime) -> datetime:
    """The first start time of a repeating meeting that is later than both
    its current start time and `after`."""
    assert meeting.repeat != Meeting.REPEAT_NEVER
    local_zone = zoneinfo.ZoneInfo(canonicalize_timezone(meeting.timezone))
    # Dates are advanced without a time zone, so that the local time is kept.
    local_start = meeting.start_time.astimezone(local_zone).replace(tzinfo=None)
    while True:
        if meeting.repeat == Meeting.REPEAT_MONTHLY:
            year = local_start.year + local_start.month // 12
            month = local_start.month % 12 + 1
            days_in_month = calendar.monthrange(year, month)[1]
            local_start = local_start.replace(
                year=year, month=month, day=min(meeting.repeat_day, days_in_month)
            )
        elif meeting.repeat == Meeting.REPEAT_WEEKLY:
            local_start += timedelta(days=7)
        else:
            local_start += timedelta(days=1)
            if meeting.repeat == Meeting.REPEAT_WEEKDAYS and local_start.weekday() >= 5:
                continue
        start_time = local_start.replace(tzinfo=local_zone).astimezone(timezone.utc)
        if start_time > after:
            return start_time


def get_accessible_meetings(user_profile: UserProfile) -> QuerySet[Meeting]:
    return Meeting.objects.filter(
        Q(organizer=user_profile)
        | Q(
            id__in=MeetingInvitee.objects.filter(
                user_profile=user_profile, invited_directly=True
            ).values("meeting_id")
        )
        | Q(stream_id__in=get_subscribed_stream_ids_for_user(user_profile)),
        realm_id=user_profile.realm_id,
    )


def access_meeting(user_profile: UserProfile, meeting_id: int, *, lock: bool = False) -> Meeting:
    meetings = get_accessible_meetings(user_profile).select_related("realm", "organizer", "stream")
    if lock:
        meetings = meetings.select_for_update(of=("self",), no_key=True)
    try:
        return meetings.get(id=meeting_id)
    except Meeting.DoesNotExist:
        raise ResourceNotFoundError(_("This meeting does not exist, or you are not invited to it."))


def access_meeting_for_change(user_profile: UserProfile, meeting_id: int) -> Meeting:
    meeting = access_meeting(user_profile, meeting_id, lock=True)
    if meeting.organizer_id != user_profile.id and not user_profile.is_realm_admin:
        raise JsonableError(_("Only the organizer or an administrator can change this meeting."))
    if is_finished(meeting, timezone_now()):
        raise JsonableError(_("This meeting is over or was canceled."))
    return meeting


def get_direct_invitee_ids(meeting: Meeting) -> set[int]:
    return set(
        MeetingInvitee.objects.filter(meeting=meeting, invited_directly=True).values_list(
            "user_profile_id", flat=True
        )
    )


def get_meeting_user_ids(meeting: Meeting) -> set[int]:
    """Everyone who can see the meeting."""
    user_ids = {meeting.organizer_id} | get_direct_invitee_ids(meeting)
    if meeting.stream_id is not None:
        user_ids |= get_user_ids_for_streams({meeting.stream_id}).get(meeting.stream_id, set())
    return user_ids


def get_meeting_fields(meetings: Collection[Meeting]) -> list[MeetingFields]:
    group_member_ids = get_user_ids_for_streams(
        {meeting.stream_id for meeting in meetings if meeting.stream_id is not None}
    )
    invitees: dict[int, list[MeetingInviteeFields]] = defaultdict(list)
    stream_ids = {meeting.id: meeting.stream_id for meeting in meetings}
    for invitee in MeetingInvitee.objects.filter(meeting_id__in=stream_ids.keys()).order_by("id"):
        stream_id = stream_ids[invitee.meeting_id]
        # Skip the responses of people who have since left the group.
        if invitee.invited_directly or (
            stream_id is not None
            and invitee.user_profile_id in group_member_ids.get(stream_id, set())
        ):
            invitees[invitee.meeting_id].append(
                MeetingInviteeFields(
                    user_id=invitee.user_profile_id,
                    response=invitee.response,
                    invited_directly=invitee.invited_directly,
                )
            )

    return [
        MeetingFields(
            id=meeting.id,
            organizer_id=meeting.organizer_id,
            stream_id=meeting.stream_id,
            title=meeting.title,
            description=meeting.description,
            is_video=meeting.is_video,
            status=meeting.status,
            start_time=datetime_to_timestamp(meeting.start_time),
            duration_minutes=meeting.duration_minutes,
            repeat=meeting.repeat,
            timezone=meeting.timezone,
            opens_at=datetime_to_timestamp(opens_at(meeting)),
            closes_at=datetime_to_timestamp(closes_at(meeting)),
            invitees=invitees[meeting.id],
        )
        for meeting in meetings
    ]


def get_meetings_for_user(user_profile: UserProfile) -> list[MeetingFields]:
    return get_meeting_fields(
        get_accessible_meetings(user_profile)
        .filter(start_time__gte=timezone_now() - PAST_MEETINGS_SHOWN)
        .order_by("start_time", "id")
    )


def get_call_server_url(meeting: Meeting) -> str:
    url = meeting.realm.jitsi_server_url or settings.JITSI_SERVER_URL
    if url is None:
        raise JsonableError(_("No call server is set up for this organization."))
    return url.rstrip("/")


def get_join_url(meeting: Meeting, user_profile: UserProfile) -> str:
    """The link must only be given to a user who may join right now."""
    url = f"{get_call_server_url(meeting)}/{meeting.room}"
    if settings.JITSI_JWT_APP_ID is not None and settings.JITSI_JWT_SECRET is not None:
        # The call server checks this token, so the link alone is not enough
        # to enter once the meeting has closed.
        is_organizer = meeting.organizer_id == user_profile.id
        token = jwt.encode(
            {
                "iss": settings.JITSI_JWT_APP_ID,
                "aud": settings.JITSI_JWT_APP_ID,
                "sub": "*",
                "room": meeting.room,
                "exp": datetime_to_timestamp(closes_at(meeting)),
                "context": {
                    "user": {
                        "id": str(user_profile.id),
                        "name": user_profile.full_name,
                        "affiliation": "owner" if is_organizer else "member",
                        "moderator": is_organizer,
                    }
                },
            },
            settings.JITSI_JWT_SECRET,
            algorithm="HS256",
        )
        url += "?" + urlencode({"jwt": token})
    if not meeting.is_video:
        url += "#config.startWithVideoMuted=true"
    return url
