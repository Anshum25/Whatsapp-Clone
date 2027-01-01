import logging
import math
from collections.abc import Collection
from datetime import datetime, timedelta

from django.conf import settings
from django.db import transaction
from django.utils.timezone import now as timezone_now
from django.utils.translation import gettext as _
from django.utils.translation import override as override_language

from zerver.actions.message_send import (
    check_message,
    do_send_messages,
    internal_prep_private_messages,
)
from zerver.lib.addressee import Addressee
from zerver.lib.event_types import MeetingRemoveEvent, MeetingUpdateEvent
from zerver.lib.exceptions import JsonableError
from zerver.lib.meetings import (
    access_meeting,
    access_meeting_for_change,
    closes_at,
    generate_room_name,
    get_call_server_url,
    get_direct_invitee_ids,
    get_join_url,
    get_local_day,
    get_meeting_fields,
    get_meeting_user_ids,
    get_next_action_time,
    get_next_occurrence,
    is_finished,
    opens_at,
)
from zerver.lib.streams import get_stream_topics_policy
from zerver.lib.timestamp import datetime_to_global_time
from zerver.lib.topic_link_util import escape_invalid_stream_topic_characters
from zerver.models import Client, Meeting, MeetingInvitee, Stream, UserProfile
from zerver.models.streams import StreamTopicsPolicyEnum
from zerver.models.users import get_system_bot
from zerver.tornado.django_api import send_event_on_commit

# The form shows whole minutes, so the current minute has partly passed.
START_TIME_TOLERANCE = timedelta(minutes=5)
# A reminder is useless when the server was down for longer than this.
START_REMINDER_LATE_CUTOFF = timedelta(minutes=10)


def check_start_time(start_time: datetime) -> None:
    if start_time < timezone_now() - START_TIME_TOLERANCE:
        raise JsonableError(_("Choose a start time in the future."))


def notify_meeting_update(meeting: Meeting) -> None:
    send_event_on_commit(
        meeting.realm,
        MeetingUpdateEvent(meeting=get_meeting_fields([meeting])[0]),
        get_meeting_user_ids(meeting),
    )


def get_meeting_message(heading: str, meeting: Meeting) -> str:
    # The apps show the second paragraph as a card with the current details.
    title = escape_invalid_stream_topic_characters(meeting.title)
    start_time = datetime_to_global_time(meeting.start_time)
    return f"{heading}\n\n[{title}](#meetings/{meeting.id}) {start_time}"


def send_meeting_messages(
    sender: UserProfile,
    client: Client,
    meeting: Meeting,
    heading: str,
    *,
    user_ids: Collection[int],
    to_stream: bool = True,
    must_send: bool = False,
) -> None:
    """Posts in the meeting's group, and in one direct conversation with the
    given users. Unless `must_send` is set, a chat where the sender may no
    longer post is skipped, so that this never blocks changing a meeting."""
    addressees = []
    if to_stream and meeting.stream is not None:
        topics_policy = get_stream_topics_policy(meeting.realm, meeting.stream)
        no_topic_allowed = topics_policy != StreamTopicsPolicyEnum.disable_empty_topic.value
        # These are the topics that the apps use for messages in groups.
        addressees.append(
            Addressee.for_stream(meeting.stream, "" if no_topic_allowed else "General")
        )
    recipient_ids = list(
        UserProfile.objects.filter(id__in=user_ids, is_active=True)
        .exclude(id=sender.id)
        .values_list("id", flat=True)
    )
    if recipient_ids:
        addressees.append(Addressee.for_user_ids(recipient_ids, meeting.realm))

    send_requests = []
    for addressee in addressees:
        try:
            send_requests.append(
                check_message(
                    sender,
                    client,
                    addressee,
                    get_meeting_message(heading, meeting),
                    meeting.realm,
                )
            )
        except JsonableError as e:
            if must_send:
                raise
            logging.info("Skipped a message about meeting %s: %s", meeting.id, e.msg)
    do_send_messages(
        send_requests,
        mark_as_read=[sender.id] if client.default_read_by_sender() else [],
    )


@transaction.atomic(durable=True)
def do_create_meeting(
    organizer: UserProfile,
    client: Client,
    *,
    title: str,
    description: str,
    is_video: bool,
    start_time: datetime | None,
    duration_minutes: int,
    repeat: str,
    timezone: str,
    stream: Stream | None,
    invitees: Collection[UserProfile],
) -> Meeting:
    """Without a `start_time`, the meeting starts now."""
    now = timezone_now()
    if start_time is None:
        start_time = now
    else:
        check_start_time(start_time)
    invitee_ids = {user.id for user in invitees} - {organizer.id}
    if stream is None and not invitee_ids:
        raise JsonableError(_("Invite at least one person or a group."))

    meeting = Meeting(
        realm=organizer.realm,
        organizer=organizer,
        stream=stream,
        title=title,
        description=description,
        is_video=is_video,
        start_time=start_time,
        duration_minutes=duration_minutes,
        repeat=repeat,
        timezone=timezone,
        repeat_day=get_local_day(start_time, timezone),
        room=generate_room_name(),
    )
    # Nobody should be invited to a meeting that cannot be joined.
    get_call_server_url(meeting)
    meeting.next_action_at = get_next_action_time(meeting, now)
    meeting.save()
    MeetingInvitee.objects.bulk_create(
        MeetingInvitee(meeting=meeting, user_profile_id=user_id, invited_directly=True)
        for user_id in sorted(invitee_ids)
    )

    # The event is sent before the messages, so that the apps already know the
    # meeting when they show its card.
    notify_meeting_update(meeting)
    with override_language(organizer.realm.default_language):
        heading = "📅 " + (
            _("Meeting starting now") if start_time <= now else _("Meeting invitation")
        )
    send_meeting_messages(organizer, client, meeting, heading, user_ids=invitee_ids, must_send=True)
    return meeting


@transaction.atomic(durable=True)
def do_update_meeting(
    acting_user: UserProfile,
    client: Client,
    meeting_id: int,
    *,
    title: str | None = None,
    description: str | None = None,
    is_video: bool | None = None,
    start_time: datetime | None = None,
    duration_minutes: int | None = None,
    repeat: str | None = None,
    timezone: str | None = None,
    invitees: Collection[UserProfile] | None = None,
) -> Meeting:
    meeting = access_meeting_for_change(acting_user, meeting_id)
    now = timezone_now()
    old_user_ids = get_meeting_user_ids(meeting)
    old_invitee_ids = get_direct_invitee_ids(meeting)

    if title is not None:
        meeting.title = title
    if description is not None:
        meeting.description = description
    if is_video is not None:
        meeting.is_video = is_video
    if duration_minutes is not None:
        meeting.duration_minutes = duration_minutes
    if repeat is not None:
        meeting.repeat = repeat

    is_moved = start_time is not None and start_time != meeting.start_time
    if is_moved:
        assert start_time is not None
        check_start_time(start_time)
        meeting.start_time = start_time
        if timezone is not None:
            meeting.timezone = timezone
        meeting.repeat_day = get_local_day(meeting.start_time, meeting.timezone)
    if is_finished(meeting, now):
        raise JsonableError(_("Choose a start time in the future."))

    invitee_ids = old_invitee_ids
    if invitees is not None:
        invitee_ids = {user.id for user in invitees} - {meeting.organizer_id}
        if meeting.stream_id is None and not invitee_ids:
            raise JsonableError(_("Invite at least one person or a group."))
        MeetingInvitee.objects.filter(
            meeting=meeting, user_profile_id__in=old_invitee_ids - invitee_ids
        ).delete()
        for user_id in sorted(invitee_ids - old_invitee_ids):
            MeetingInvitee.objects.update_or_create(
                meeting=meeting, user_profile_id=user_id, defaults={"invited_directly": True}
            )

    user_ids = get_meeting_user_ids(meeting)
    removed_user_ids = old_user_ids - user_ids
    if removed_user_ids and now < opens_at(meeting):
        # Someone who joined an earlier occurrence knows the old room.
        meeting.room = generate_room_name()
    meeting.next_action_at = get_next_action_time(meeting, now)
    meeting.save()

    notify_meeting_update(meeting)
    if removed_user_ids:
        send_event_on_commit(
            meeting.realm, MeetingRemoveEvent(meeting_id=meeting.id), removed_user_ids
        )

    new_invitee_ids = invitee_ids - old_invitee_ids
    with override_language(meeting.realm.default_language):
        invitation_heading = "📅 " + _("Meeting invitation")
        moved_heading = "📅 " + _("Meeting moved to a new time")
    if is_moved:
        send_meeting_messages(
            acting_user,
            client,
            meeting,
            moved_heading,
            user_ids=(invitee_ids - new_invitee_ids) | get_other_organizer(meeting, acting_user),
        )
    if new_invitee_ids:
        send_meeting_messages(
            acting_user,
            client,
            meeting,
            invitation_heading,
            user_ids=new_invitee_ids,
            to_stream=False,
        )
    return meeting


def get_other_organizer(meeting: Meeting, acting_user: UserProfile) -> set[int]:
    """The organizer has to hear about a change that an administrator made."""
    return set() if meeting.organizer_id == acting_user.id else {meeting.organizer_id}


def move_to_next_occurrence(meeting: Meeting, *, old_status: str) -> None:
    """Keeps the current occurrence of a repeating meeting as a separate row,
    and changes `meeting` into the next one."""
    now = timezone_now()
    past_meeting = Meeting.objects.create(
        realm=meeting.realm,
        organizer=meeting.organizer,
        stream=meeting.stream,
        title=meeting.title,
        description=meeting.description,
        is_video=meeting.is_video,
        status=old_status,
        start_time=meeting.start_time,
        duration_minutes=meeting.duration_minutes,
        repeat=Meeting.REPEAT_NEVER,
        timezone=meeting.timezone,
        repeat_day=meeting.repeat_day,
        room=meeting.room,
        date_created=meeting.date_created,
    )
    MeetingInvitee.objects.bulk_create(
        MeetingInvitee(
            meeting=past_meeting,
            user_profile_id=invitee.user_profile_id,
            response=invitee.response,
            invited_directly=invitee.invited_directly,
        )
        for invitee in MeetingInvitee.objects.filter(meeting=meeting)
    )

    meeting.start_time = get_next_occurrence(meeting, after=now)
    meeting.room = generate_room_name()
    meeting.next_action_at = get_next_action_time(meeting, now)
    meeting.save(update_fields=["start_time", "room", "next_action_at"])
    notify_meeting_update(past_meeting)
    notify_meeting_update(meeting)


@transaction.atomic(durable=True)
def do_cancel_meeting(
    acting_user: UserProfile, client: Client, meeting_id: int, *, only_next: bool
) -> None:
    """With `only_next`, a repeating meeting skips one occurrence."""
    meeting = access_meeting_for_change(acting_user, meeting_id)
    skipped = only_next and meeting.repeat != Meeting.REPEAT_NEVER
    if skipped:
        move_to_next_occurrence(meeting, old_status=Meeting.STATUS_CANCELED)
    else:
        meeting.status = Meeting.STATUS_CANCELED
        meeting.next_action_at = None
        meeting.save(update_fields=["status", "next_action_at"])
        notify_meeting_update(meeting)

    with override_language(meeting.realm.default_language):
        heading = "🚫 " + (
            _("One meeting was skipped. This is the next one") if skipped else _("Meeting canceled")
        )
    send_meeting_messages(
        acting_user,
        client,
        meeting,
        heading,
        user_ids=get_direct_invitee_ids(meeting) | get_other_organizer(meeting, acting_user),
    )


@transaction.atomic(durable=True)
def do_end_meeting(acting_user: UserProfile, meeting_id: int) -> None:
    meeting = access_meeting_for_change(acting_user, meeting_id)
    if timezone_now() < opens_at(meeting):
        raise JsonableError(_("This meeting has not started yet."))
    if meeting.repeat != Meeting.REPEAT_NEVER:
        move_to_next_occurrence(meeting, old_status=Meeting.STATUS_ENDED)
        return
    meeting.status = Meeting.STATUS_ENDED
    meeting.next_action_at = None
    meeting.save(update_fields=["status", "next_action_at"])
    notify_meeting_update(meeting)


@transaction.atomic(durable=True)
def do_respond_to_meeting(user_profile: UserProfile, meeting_id: int, response: str) -> None:
    meeting = access_meeting(user_profile, meeting_id, lock=True)
    if meeting.organizer_id == user_profile.id:
        raise JsonableError(_("You are the organizer of this meeting."))
    if is_finished(meeting, timezone_now()):
        raise JsonableError(_("This meeting is over or was canceled."))
    MeetingInvitee.objects.update_or_create(
        meeting=meeting,
        user_profile=user_profile,
        defaults={"response": response},
        create_defaults={"response": response, "invited_directly": False},
    )
    notify_meeting_update(meeting)


def check_join_meeting(user_profile: UserProfile, meeting_id: int) -> str:
    meeting = access_meeting(user_profile, meeting_id)
    now = timezone_now()
    if is_finished(meeting, now):
        raise JsonableError(_("This meeting is over or was canceled."))
    if now < opens_at(meeting):
        raise JsonableError(_("You can join 10 minutes before the meeting starts."))
    return get_join_url(meeting, user_profile)


def send_meeting_reminders(meeting: Meeting, now: datetime) -> None:
    declined_user_ids = MeetingInvitee.objects.filter(
        meeting=meeting, response=MeetingInvitee.RESPONSE_DECLINED
    ).values_list("user_profile_id", flat=True)
    users = UserProfile.objects.filter(
        id__in=get_meeting_user_ids(meeting) - set(declined_user_ids),
        is_active=True,
        is_bot=False,
    ).select_related("realm")
    minutes_left = math.ceil((meeting.start_time - now) / timedelta(minutes=1))
    messages = []
    for user in users:
        with override_language(user.default_language):
            heading = "⏰ " + (
                _("Your meeting starts in {minutes} min").format(minutes=minutes_left)
                if minutes_left > 0
                else _("Your meeting is starting now")
            )
            messages.append((user, get_meeting_message(heading, meeting)))
    notification_bot = get_system_bot(settings.NOTIFICATION_BOT, meeting.realm_id)
    do_send_messages(internal_prep_private_messages(meeting.realm, notification_bot, messages))


def perform_meeting_action(meeting: Meeting, now: datetime) -> None:
    if now >= closes_at(meeting):
        # Without its organizer, nobody may be left who can stop the series.
        if meeting.repeat != Meeting.REPEAT_NEVER and meeting.organizer.is_active:
            move_to_next_occurrence(meeting, old_status=Meeting.STATUS_ENDED)
        else:
            meeting.status = Meeting.STATUS_ENDED
            meeting.save(update_fields=["status"])
            notify_meeting_update(meeting)
    elif now < meeting.start_time + START_REMINDER_LATE_CUTOFF:
        send_meeting_reminders(meeting, now)


def try_perform_one_meeting_action() -> bool:
    """Called every minute by the deliver_scheduled_messages worker. Returns
    whether there was something to do, even if it failed."""
    now = timezone_now()
    with transaction.atomic(durable=True):
        meeting = (
            Meeting.objects.filter(next_action_at__lte=now, realm__deactivated=False)
            .select_related("realm", "organizer", "stream")
            .select_for_update(of=("self",), no_key=True)
            .order_by("next_action_at")
            .first()
        )
        if meeting is None:
            return False
        try:
            with transaction.atomic():
                perform_meeting_action(meeting, now)
        except Exception:
            # One broken meeting must not stop the reminders of all others.
            logging.exception("Reminder for meeting %s failed", meeting.id, stack_info=True)
            meeting.refresh_from_db()
        meeting.next_action_at = get_next_action_time(meeting, now)
        if meeting.next_action_at is not None and meeting.next_action_at <= now:
            # Only when moving to the next occurrence failed.
            meeting.next_action_at = now + timedelta(hours=1)
        meeting.save(update_fields=["next_action_at"])
    return True
