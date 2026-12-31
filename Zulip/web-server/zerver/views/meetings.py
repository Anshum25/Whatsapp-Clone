from typing import Annotated, Literal

from django.http import HttpRequest, HttpResponse
from django.utils.translation import gettext as _
from pydantic import AfterValidator, Json, StringConstraints

from zerver.actions.meetings import (
    check_join_meeting,
    do_cancel_meeting,
    do_create_meeting,
    do_end_meeting,
    do_respond_to_meeting,
    do_update_meeting,
)
from zerver.lib.exceptions import JsonableError
from zerver.lib.meetings import get_meeting_fields, get_meetings_for_user
from zerver.lib.request import RequestNotes
from zerver.lib.response import json_success
from zerver.lib.streams import access_stream_by_id
from zerver.lib.timestamp import timestamp_to_datetime
from zerver.lib.typed_endpoint import PathOnly, typed_endpoint
from zerver.lib.typed_endpoint_validators import timezone_validator
from zerver.lib.users import bulk_access_users_by_id
from zerver.models import Client, Meeting, Stream, UserProfile


def join_lines(value: str) -> str:
    return " ".join(value.split())


Title = Annotated[
    str,
    StringConstraints(min_length=1, max_length=Meeting.MAX_TITLE_LENGTH, strip_whitespace=True),
    AfterValidator(join_lines),
]
Description = Annotated[
    str, StringConstraints(max_length=Meeting.MAX_DESCRIPTION_LENGTH, strip_whitespace=True)
]
Repeat = Literal["never", "daily", "weekdays", "weekly", "monthly"]
Timezone = Annotated[str, timezone_validator()]


def get_client(request: HttpRequest) -> Client:
    client = RequestNotes.get_notes(request).client
    assert client is not None
    return client


def check_duration(duration_minutes: int) -> None:
    if not 5 <= duration_minutes <= Meeting.MAX_DURATION_MINUTES:
        raise JsonableError(_("A meeting can last from 5 minutes to 8 hours."))


def access_invitees(user_profile: UserProfile, invitee_ids: list[int]) -> set[UserProfile]:
    if len(invitee_ids) > Meeting.MAX_DIRECT_INVITEES:
        raise JsonableError(
            _("You can invite up to {count} people. For more, invite a group.").format(
                count=Meeting.MAX_DIRECT_INVITEES
            )
        )
    return bulk_access_users_by_id(invitee_ids, acting_user=user_profile, for_admin=False)


def access_group(user_profile: UserProfile, stream_id: int) -> Stream:
    stream, sub = access_stream_by_id(user_profile, stream_id)
    if sub is None or stream.is_broadcast:
        raise JsonableError(_("Choose a group that you are a member of."))
    return stream


def get_meetings(request: HttpRequest, user_profile: UserProfile) -> HttpResponse:
    meetings = [meeting.model_dump() for meeting in get_meetings_for_user(user_profile)]
    return json_success(request, data={"meetings": meetings})


def meeting_response(request: HttpRequest, meeting: Meeting) -> HttpResponse:
    return json_success(request, data={"meeting": get_meeting_fields([meeting])[0].model_dump()})


@typed_endpoint
def create_meeting(
    request: HttpRequest,
    user_profile: UserProfile,
    *,
    title: Title,
    description: Description = "",
    is_video: Json[bool] = True,
    start_time: Json[int] | None = None,
    duration_minutes: Json[int],
    repeat: Repeat = "never",
    timezone: Timezone,
    stream_id: Json[int] | None = None,
    invitee_ids: Json[list[int]] | None = None,
) -> HttpResponse:
    if not user_profile.can_create_call_links():
        raise JsonableError(_("You do not have permission to start meetings."))
    check_duration(duration_minutes)
    meeting = do_create_meeting(
        user_profile,
        get_client(request),
        title=title,
        description=description,
        is_video=is_video,
        start_time=None if start_time is None else timestamp_to_datetime(start_time),
        duration_minutes=duration_minutes,
        repeat=repeat,
        timezone=timezone,
        stream=None if stream_id is None else access_group(user_profile, stream_id),
        invitees=access_invitees(user_profile, invitee_ids or []),
    )
    return meeting_response(request, meeting)


@typed_endpoint
def update_meeting(
    request: HttpRequest,
    user_profile: UserProfile,
    *,
    meeting_id: PathOnly[int],
    title: Title | None = None,
    description: Description | None = None,
    is_video: Json[bool] | None = None,
    start_time: Json[int] | None = None,
    duration_minutes: Json[int] | None = None,
    repeat: Repeat | None = None,
    timezone: Timezone | None = None,
    invitee_ids: Json[list[int]] | None = None,
) -> HttpResponse:
    if duration_minutes is not None:
        check_duration(duration_minutes)
    meeting = do_update_meeting(
        user_profile,
        get_client(request),
        meeting_id,
        title=title,
        description=description,
        is_video=is_video,
        start_time=None if start_time is None else timestamp_to_datetime(start_time),
        duration_minutes=duration_minutes,
        repeat=repeat,
        timezone=timezone,
        invitees=None if invitee_ids is None else access_invitees(user_profile, invitee_ids),
    )
    return meeting_response(request, meeting)


@typed_endpoint
def cancel_meeting(
    request: HttpRequest,
    user_profile: UserProfile,
    *,
    meeting_id: PathOnly[int],
    only_next: Json[bool] = False,
) -> HttpResponse:
    do_cancel_meeting(user_profile, get_client(request), meeting_id, only_next=only_next)
    return json_success(request)


@typed_endpoint
def end_meeting(
    request: HttpRequest, user_profile: UserProfile, *, meeting_id: PathOnly[int]
) -> HttpResponse:
    do_end_meeting(user_profile, meeting_id)
    return json_success(request)


@typed_endpoint
def respond_to_meeting(
    request: HttpRequest,
    user_profile: UserProfile,
    *,
    meeting_id: PathOnly[int],
    response: Literal["accepted", "maybe", "declined"],
) -> HttpResponse:
    do_respond_to_meeting(user_profile, meeting_id, response)
    return json_success(request)


@typed_endpoint
def join_meeting(
    request: HttpRequest, user_profile: UserProfile, *, meeting_id: PathOnly[int]
) -> HttpResponse:
    return json_success(request, data={"url": check_join_meeting(user_profile, meeting_id)})
