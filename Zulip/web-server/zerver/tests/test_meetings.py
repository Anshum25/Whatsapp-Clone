import re
from datetime import datetime, timedelta, timezone
from typing import Any
from unittest import mock

import jwt
import time_machine
from django.test import override_settings
from typing_extensions import override

from zerver.actions.meetings import (
    do_create_meeting,
    do_respond_to_meeting,
    send_meeting_reminders,
    try_perform_one_meeting_action,
)
from zerver.actions.realm_settings import do_change_realm_permission_group_setting
from zerver.actions.streams import do_deactivate_stream
from zerver.actions.users import do_deactivate_user
from zerver.lib.meetings import get_next_occurrence
from zerver.lib.test_classes import ZulipTestCase
from zerver.lib.test_helpers import queries_captured
from zerver.lib.timestamp import datetime_to_timestamp
from zerver.models import Meeting, MeetingInvitee, Message, NamedUserGroup, UserProfile
from zerver.models.clients import get_client
from zerver.models.groups import SystemGroups
from zerver.models.realms import get_realm

# A Monday.
NOW = datetime(2027, 1, 4, 9, 0, tzinfo=timezone.utc)
TOMORROW = NOW + timedelta(days=1)


class MeetingTestCase(ZulipTestCase):
    @override
    def setUp(self) -> None:
        super().setUp()
        self.organizer = self.example_user("hamlet")
        self.invitee = self.example_user("cordelia")
        self.outsider = self.example_user("othello")
        traveler = time_machine.travel(NOW, tick=False)
        self.clock = traveler.start()
        self.addCleanup(traveler.stop)

    def create_meeting(self, **kwargs: Any) -> Meeting:
        options: dict[str, Any] = {
            "title": "Weekly review",
            "description": "",
            "is_video": True,
            "start_time": TOMORROW,
            "duration_minutes": 30,
            "repeat": "never",
            "timezone": "Asia/Kolkata",
            "stream": None,
            "invitees": [self.invitee],
        }
        return do_create_meeting(self.organizer, get_client("website"), **(options | kwargs))

    def run_worker(self) -> int:
        count = 0
        while try_perform_one_meeting_action():
            count += 1
            self.assertLess(count, 20)
        return count

    def get_reminders(self, user: UserProfile) -> list[str]:
        return list(
            Message.objects.filter(
                sender__email="notification-bot@zulip.com",
                usermessage__user_profile=user,
                content__isnull=False,
                date_sent__gte=NOW,
            )
            .order_by("id")
            .values_list("content", flat=True)
        )

    def listed_ids(self, user: UserProfile) -> list[int]:
        self.login_user(user)
        response = self.assert_json_success(self.client_get("/json/meetings"))
        return [meeting["id"] for meeting in response["meetings"]]


class MeetingApiTest(MeetingTestCase):
    def post_meeting(self, **kwargs: Any) -> Any:
        self.login_user(self.organizer)
        params = {
            "title": "Budget",
            "start_time": datetime_to_timestamp(TOMORROW),
            "duration_minutes": 30,
            "timezone": "Asia/Kolkata",
            "invitee_ids": f"[{self.invitee.id}]",
        } | kwargs
        return self.client_post(
            "/json/meetings", {name: value for name, value in params.items() if value is not None}
        )

    def test_create_for_people(self) -> None:
        response = self.assert_json_success(
            self.post_meeting(title="  Budget\n *draft* [x]  ", description="Bring numbers")
        )
        meeting = Meeting.objects.get(id=response["meeting"]["id"])
        self.assertEqual(meeting.title, "Budget *draft* [x]")
        self.assertEqual(
            response["meeting"],
            {
                "id": meeting.id,
                "organizer_id": self.organizer.id,
                "stream_id": None,
                "title": "Budget *draft* [x]",
                "description": "Bring numbers",
                "is_video": True,
                "status": "scheduled",
                "start_time": datetime_to_timestamp(TOMORROW),
                "duration_minutes": 30,
                "repeat": "never",
                "timezone": "Asia/Kolkata",
                "opens_at": datetime_to_timestamp(TOMORROW - timedelta(minutes=10)),
                "closes_at": datetime_to_timestamp(TOMORROW + timedelta(minutes=90)),
                "invitees": [
                    {"user_id": self.invitee.id, "response": "pending", "invited_directly": True}
                ],
            },
        )
        self.assertNotIn(meeting.room, str(response))

        message = self.get_last_message()
        self.assertEqual(message.sender_id, self.organizer.id)
        assert message.rendered_content is not None
        # Special characters in the title must not break the link.
        self.assertIn(
            f'<a href="#meetings/{meeting.id}">Budget &#42;draft&#42; &#91;x&#93;</a>',
            message.rendered_content,
        )
        self.assertIn('<time datetime="2027-01-05T09:00:00Z">', message.rendered_content)

        self.assertEqual(self.listed_ids(self.organizer), [meeting.id])
        self.assertEqual(self.listed_ids(self.invitee), [meeting.id])
        self.assertEqual(self.listed_ids(self.outsider), [])

    def test_title_cannot_mention(self) -> None:
        self.assert_json_success(self.post_meeting(title="@**all** @**King Hamlet**"))
        rendered_content = self.get_last_message().rendered_content
        assert rendered_content is not None
        self.assertNotIn("user-mention", rendered_content)

    def test_create_for_group(self) -> None:
        stream = self.make_stream("Team", invite_only=True)
        for user in (self.organizer, self.invitee):
            self.subscribe(user, "Team")
        response = self.assert_json_success(
            self.post_meeting(stream_id=stream.id, invitee_ids=None)
        )
        meeting_id = response["meeting"]["id"]
        message = self.get_last_message()
        self.assertEqual(message.recipient_id, stream.recipient_id)
        self.assertIn(f"(#meetings/{meeting_id})", message.content)

        self.assertEqual(self.listed_ids(self.invitee), [meeting_id])
        # Access follows the membership of the group.
        self.assertEqual(self.listed_ids(self.outsider), [])
        self.subscribe(self.outsider, "Team")
        self.assertEqual(self.listed_ids(self.outsider), [meeting_id])
        do_respond_to_meeting(self.outsider, meeting_id, "accepted")
        self.unsubscribe(self.outsider, "Team")
        self.assertEqual(self.listed_ids(self.outsider), [])
        self.login_user(self.organizer)
        response = self.assert_json_success(self.client_get("/json/meetings"))
        self.assertEqual(response["meetings"][0]["invitees"], [])

    def test_meet_now(self) -> None:
        response = self.assert_json_success(self.post_meeting(start_time=None, is_video="false"))
        self.assertEqual(response["meeting"]["start_time"], datetime_to_timestamp(NOW))
        self.assertIn("Meeting starting now", self.get_last_message().content)
        # The invitation is the only message.
        self.assertEqual(self.run_worker(), 0)

        result = self.client_post(f"/json/meetings/{response['meeting']['id']}/join")
        url = self.assert_json_success(result)["url"]
        self.assertRegex(
            url,
            r"^https://meet\.jit\.si/nivasky[0-9a-f]{32}#config\.startWithVideoMuted=true$",
        )

    def test_create_errors(self) -> None:
        def check(message: str, **kwargs: Any) -> None:
            self.assert_json_error(self.post_meeting(**kwargs), message)

        check("title cannot be blank", title="  ")
        check("title is too long (limit: 100 characters)", title="a" * 101)
        check("A meeting can last from 5 minutes to 8 hours.", duration_minutes=481)
        check("A meeting can last from 5 minutes to 8 hours.", duration_minutes=0)
        check(
            "Invalid timezone: Value error, Not a recognized time zone",
            timezone="Mars/Base",
        )
        check(
            "Choose a start time in the future.",
            start_time=datetime_to_timestamp(NOW - timedelta(hours=1)),
        )
        check("Invite at least one person or a group.", invitee_ids="[]")
        check("Invite at least one person or a group.", invitee_ids=f"[{self.organizer.id}]")
        check("No such user", invitee_ids="[999999]")
        check(
            "You can invite up to 100 people. For more, invite a group.",
            invitee_ids=str(list(range(101))),
        )
        check(
            "Choose a group that you are a member of.",
            stream_id=self.make_stream("Not mine").id,
        )
        channel = self.make_stream("News")
        channel.is_broadcast = True
        channel.save()
        self.subscribe(self.organizer, "News")
        check("Choose a group that you are a member of.", stream_id=channel.id)
        check("Invalid channel ID", stream_id=self.make_stream("Secret", invite_only=True).id)

        with override_settings(JITSI_SERVER_URL=None):
            check("No call server is set up for this organization.")
        self.assertFalse(Meeting.objects.exists())

    def test_create_permission(self) -> None:
        realm = get_realm("zulip")
        admins = NamedUserGroup.objects.get(
            name=SystemGroups.ADMINISTRATORS, realm_for_sharding=realm, is_system_group=True
        )
        do_change_realm_permission_group_setting(
            realm, "can_create_calls_group", admins.usergroup_ptr, acting_user=None
        )
        self.assert_json_error(self.post_meeting(), "You do not have permission to start meetings.")

    def test_failed_invitation_creates_nothing(self) -> None:
        stream = self.make_stream("Quiet")
        self.subscribe(self.organizer, "Quiet")
        nobody = NamedUserGroup.objects.get(
            name=SystemGroups.NOBODY, realm_for_sharding=stream.realm, is_system_group=True
        )
        stream.can_send_message_group = nobody.usergroup_ptr
        stream.save()
        result = self.post_meeting(stream_id=stream.id)
        self.assert_json_error_contains(result, "do not have permission")
        self.assertFalse(Meeting.objects.exists())

    def test_respond(self) -> None:
        meeting = self.create_meeting()
        url = f"/json/meetings/{meeting.id}/response"
        self.login_user(self.invitee)
        for response in ("accepted", "declined"):
            with self.capture_send_event_calls(expected_num_events=1) as events:
                self.assert_json_success(self.client_post(url, {"response": response}))
            self.assertEqual(set(events[0]["users"]), {self.organizer.id, self.invitee.id})
            invitee = MeetingInvitee.objects.get(meeting=meeting)
            self.assertEqual(invitee.response, response)
            self.assertTrue(invitee.invited_directly)
        self.assert_json_error(self.client_post(url, {"response": "pending"}), "Invalid response")

        self.login_user(self.organizer)
        self.assert_json_error(
            self.client_post(url, {"response": "accepted"}),
            "You are the organizer of this meeting.",
        )
        self.login_user(self.outsider)
        self.assert_json_error(
            self.client_post(url, {"response": "accepted"}),
            "This meeting does not exist, or you are not invited to it.",
            status_code=404,
        )

    def test_join_window(self) -> None:
        meeting = self.create_meeting()
        url = f"/json/meetings/{meeting.id}/join"
        self.login_user(self.invitee)

        self.clock.move_to(TOMORROW - timedelta(minutes=11))
        self.assert_json_error(
            self.client_post(url), "You can join 10 minutes before the meeting starts."
        )
        for moment in (TOMORROW - timedelta(minutes=10), TOMORROW + timedelta(minutes=89)):
            self.clock.move_to(moment)
            response = self.assert_json_success(self.client_post(url))
            self.assertEqual(response["url"], f"https://meet.jit.si/{meeting.room}")
        self.clock.move_to(TOMORROW + timedelta(minutes=90))
        self.assert_json_error(self.client_post(url), "This meeting is over or was canceled.")

    def test_outsider_cannot_join_or_change(self) -> None:
        meeting = self.create_meeting(start_time=NOW)
        error = "This meeting does not exist, or you are not invited to it."
        # An administrator who is not invited is an outsider too.
        for user in (self.outsider, self.example_user("iago")):
            self.login_user(user)
            for action in ("join", "end", "cancel"):
                result = self.client_post(f"/json/meetings/{meeting.id}/{action}")
                self.assert_json_error(result, error, status_code=404)
            result = self.client_patch(f"/json/meetings/{meeting.id}", {"title": "Mine"})
            self.assert_json_error(result, error, status_code=404)

        self.login_user(self.invitee)
        for action in ("end", "cancel"):
            result = self.client_post(f"/json/meetings/{meeting.id}/{action}")
            self.assert_json_error(
                result, "Only the organizer or an administrator can change this meeting."
            )

    @override_settings(JITSI_JWT_APP_ID="nivasky", JITSI_JWT_SECRET="s" * 32)
    def test_join_with_token(self) -> None:
        meeting = self.create_meeting(start_time=NOW)
        meeting.realm.jitsi_server_url = "https://meet.example.com/"
        meeting.realm.save()
        for user, is_moderator in ((self.organizer, True), (self.invitee, False)):
            self.login_user(user)
            result = self.client_post(f"/json/meetings/{meeting.id}/join")
            url, token = self.assert_json_success(result)["url"].split("?jwt=")
            self.assertEqual(url, f"https://meet.example.com/{meeting.room}")
            payload = jwt.decode(
                token,
                "s" * 32,
                algorithms=["HS256"],
                audience="nivasky",
                options={"verify_exp": False},
            )
            self.assertEqual(payload["room"], meeting.room)
            self.assertEqual(payload["exp"], datetime_to_timestamp(NOW + timedelta(minutes=90)))
            self.assertEqual(payload["context"]["user"]["name"], user.full_name)
            self.assertEqual(payload["context"]["user"]["moderator"], is_moderator)

    def test_update(self) -> None:
        meeting = self.create_meeting()
        room = meeting.room
        self.login_user(self.organizer)
        url = f"/json/meetings/{meeting.id}"
        message_id = self.get_last_message().id

        # Changing the details alone does not send messages.
        self.assert_json_success(
            self.client_patch(url, {"title": "Plan", "duration_minutes": 45, "repeat": "daily"})
        )
        meeting.refresh_from_db()
        self.assertEqual(
            (meeting.title, meeting.duration_minutes, meeting.repeat), ("Plan", 45, "daily")
        )
        self.assertEqual(self.get_last_message().id, message_id)

        new_start_time = TOMORROW + timedelta(days=1)
        self.assert_json_success(
            self.client_patch(
                url,
                {"start_time": datetime_to_timestamp(new_start_time), "timezone": "Europe/Paris"},
            )
        )
        meeting.refresh_from_db()
        self.assertEqual(meeting.start_time, new_start_time)
        self.assertEqual(meeting.timezone, "Europe/Paris")
        self.assertEqual(meeting.next_action_at, new_start_time - timedelta(minutes=10))
        self.assertIn("Meeting moved to a new time", self.get_last_message().content)
        self.assertEqual(meeting.room, room)

        self.assert_json_error(
            self.client_patch(url, {"start_time": datetime_to_timestamp(NOW - timedelta(days=1))}),
            "Choose a start time in the future.",
        )
        self.assert_json_error(
            self.client_patch(url, {"invitee_ids": "[]"}),
            "Invite at least one person or a group.",
        )

    def test_replace_invitee(self) -> None:
        meeting = self.create_meeting()
        room = meeting.room
        self.login_user(self.organizer)
        with self.capture_send_event_calls(expected_num_events=3) as events:
            self.assert_json_success(
                self.client_patch(
                    f"/json/meetings/{meeting.id}", {"invitee_ids": f"[{self.outsider.id}]"}
                )
            )
        self.assertEqual(events[0]["event"]["op"], "update")
        self.assertEqual(set(events[0]["users"]), {self.organizer.id, self.outsider.id})
        self.assertEqual(
            events[1]["event"], {"type": "meeting", "op": "remove", "meeting_id": meeting.id}
        )
        self.assertEqual(events[1]["users"], [self.invitee.id])
        self.assertIn("Meeting invitation", self.get_last_message().content)
        self.assertEqual(self.listed_ids(self.invitee), [])
        meeting.refresh_from_db()
        self.assertNotEqual(meeting.room, room)

    def test_admin_invitee_can_cancel(self) -> None:
        admin = self.example_user("iago")
        meeting = self.create_meeting(invitees=[admin, self.invitee])
        self.login_user(admin)
        self.assert_json_success(self.client_post(f"/json/meetings/{meeting.id}/cancel"))
        meeting.refresh_from_db()
        self.assertEqual(meeting.status, "canceled")
        self.assertIsNone(meeting.next_action_at)
        message = self.get_last_message()
        self.assertIn("Meeting canceled", message.content)
        # The organizer is told as well.
        self.assertEqual(
            {user_message.user_profile_id for user_message in message.usermessage_set.all()},
            {admin.id, self.organizer.id, self.invitee.id},
        )
        for action in ("cancel", "join"):
            self.assert_json_error(
                self.client_post(f"/json/meetings/{meeting.id}/{action}"),
                "This meeting is over or was canceled.",
            )
        self.assert_json_error(
            self.client_post(f"/json/meetings/{meeting.id}/response", {"response": "maybe"}),
            "This meeting is over or was canceled.",
        )

    def test_cancel_when_group_is_archived(self) -> None:
        stream = self.make_stream("Team")
        for user in (self.organizer, self.invitee):
            self.subscribe(user, "Team")
        meeting = self.create_meeting(stream=stream, invitees=[])
        do_deactivate_stream(stream, acting_user=None)
        meeting.refresh_from_db()
        self.login_user(self.organizer)
        with self.assertLogs(level="INFO") as logs:
            self.assert_json_success(self.client_post(f"/json/meetings/{meeting.id}/cancel"))
        self.assertIn(f"Skipped a message about meeting {meeting.id}", logs.output[0])
        meeting.refresh_from_db()
        self.assertEqual(meeting.status, "canceled")

    def test_skip_one_occurrence(self) -> None:
        meeting = self.create_meeting(repeat="weekly")
        do_respond_to_meeting(self.invitee, meeting.id, "accepted")
        self.login_user(self.organizer)
        self.assert_json_success(
            self.client_post(f"/json/meetings/{meeting.id}/cancel", {"only_next": "true"})
        )
        meeting.refresh_from_db()
        self.assertEqual(meeting.status, "scheduled")
        self.assertEqual(meeting.start_time, TOMORROW + timedelta(days=7))
        skipped = Meeting.objects.exclude(id=meeting.id).get()
        self.assertEqual((skipped.status, skipped.start_time), ("canceled", TOMORROW))
        self.assertEqual(skipped.repeat, "never")
        self.assertNotEqual(skipped.room, meeting.room)
        for row in MeetingInvitee.objects.all():
            self.assertEqual(row.response, "accepted")
        self.assertIn("This is the next one", self.get_last_message().content)

    def test_end(self) -> None:
        meeting = self.create_meeting()
        self.login_user(self.organizer)
        url = f"/json/meetings/{meeting.id}/end"
        self.assert_json_error(self.client_post(url), "This meeting has not started yet.")
        self.clock.move_to(TOMORROW + timedelta(minutes=5))
        self.assert_json_success(self.client_post(url))
        meeting.refresh_from_db()
        self.assertEqual(meeting.status, "ended")

        meeting = self.create_meeting(start_time=TOMORROW + timedelta(minutes=5), repeat="daily")
        self.assert_json_success(self.client_post(f"/json/meetings/{meeting.id}/end"))
        meeting.refresh_from_db()
        self.assertEqual(meeting.status, "scheduled")
        self.assertEqual(meeting.start_time, TOMORROW + timedelta(days=1, minutes=5))

    def test_old_meetings_are_not_listed(self) -> None:
        meeting = self.create_meeting()
        self.clock.move_to(TOMORROW + timedelta(days=59))
        self.assertEqual(self.listed_ids(self.invitee), [meeting.id])
        self.clock.move_to(TOMORROW + timedelta(days=61))
        self.assertEqual(self.listed_ids(self.invitee), [])

    def test_list_query_count(self) -> None:
        stream = self.make_stream("Team")
        self.subscribe(self.organizer, "Team")
        self.login_user(self.organizer)
        counts = []
        for _ in range(2):
            self.create_meeting(stream=stream)
            with queries_captured() as queries:
                self.assert_json_success(self.client_get("/json/meetings"))
            counts.append(len(queries))
        self.assertEqual(counts[0], counts[1])


class MeetingWorkerTest(MeetingTestCase):
    def test_reminders(self) -> None:
        declined = self.example_user("othello")
        deactivated = self.example_user("aaron")
        meeting = self.create_meeting(invitees=[self.invitee, declined, deactivated])
        do_respond_to_meeting(declined, meeting.id, "declined")
        do_deactivate_user(deactivated, acting_user=None)
        self.assertEqual(self.run_worker(), 0)

        self.clock.move_to(TOMORROW - timedelta(minutes=9, seconds=30))
        self.assertEqual(self.run_worker(), 1)
        self.clock.move_to(TOMORROW)
        self.assertEqual(self.run_worker(), 1)
        self.clock.move_to(TOMORROW + timedelta(days=3))
        self.assertEqual(self.run_worker(), 0)

        for user in (self.organizer, self.invitee):
            reminders = self.get_reminders(user)
            self.assert_length(reminders, 2)
            self.assertIn("Your meeting starts in 10 min", reminders[0])
            self.assertIn("Your meeting is starting now", reminders[1])
            self.assertIn(f"(#meetings/{meeting.id})", reminders[1])
        for user in (declined, deactivated):
            self.assertEqual(self.get_reminders(user), [])

    def test_group_members_are_reminded(self) -> None:
        stream = self.make_stream("Team")
        self.subscribe(self.organizer, "Team")
        self.create_meeting(stream=stream, invitees=[])
        self.subscribe(self.outsider, "Team")
        self.clock.move_to(TOMORROW)
        self.run_worker()
        self.assert_length(self.get_reminders(self.outsider), 1)
        self.assertEqual(self.get_reminders(self.invitee), [])

    def test_no_late_reminders(self) -> None:
        meeting = self.create_meeting()
        self.clock.move_to(TOMORROW + timedelta(minutes=20))
        self.assertEqual(self.run_worker(), 1)
        self.assertEqual(self.get_reminders(self.invitee), [])
        meeting.refresh_from_db()
        self.assertIsNone(meeting.next_action_at)

        # The server was down during the whole meeting.
        meeting = self.create_meeting(start_time=TOMORROW + timedelta(days=1))
        self.clock.move_to(TOMORROW + timedelta(days=5))
        self.assertEqual(self.run_worker(), 1)
        self.assertEqual(self.get_reminders(self.invitee), [])

    def test_repeating_meeting(self) -> None:
        meeting = self.create_meeting(repeat="daily")
        self.clock.move_to(TOMORROW)
        self.run_worker()
        self.clock.move_to(TOMORROW + timedelta(minutes=90))
        self.assertEqual(self.run_worker(), 1)
        meeting.refresh_from_db()
        self.assertEqual(meeting.start_time, TOMORROW + timedelta(days=1))
        past_meeting = Meeting.objects.exclude(id=meeting.id).get()
        self.assertEqual((past_meeting.status, past_meeting.start_time), ("ended", TOMORROW))

        # Occurrences that were missed while the server was down are skipped.
        self.clock.move_to(TOMORROW + timedelta(days=4, hours=3))
        self.run_worker()
        meeting.refresh_from_db()
        self.assertEqual(meeting.start_time, TOMORROW + timedelta(days=5))

    def test_series_ends_when_organizer_is_deactivated(self) -> None:
        meeting = self.create_meeting(repeat="daily")
        do_deactivate_user(self.organizer, acting_user=None)
        self.clock.move_to(TOMORROW + timedelta(hours=2))
        self.assertEqual(self.run_worker(), 1)
        meeting.refresh_from_db()
        self.assertEqual((meeting.status, meeting.next_action_at), ("ended", None))

    def test_failure_does_not_block_other_meetings(self) -> None:
        broken = self.create_meeting(title="Broken")
        self.create_meeting(start_time=TOMORROW + timedelta(minutes=1))
        self.clock.move_to(TOMORROW + timedelta(minutes=1))
        original = send_meeting_reminders

        def send(meeting: Meeting, now: datetime) -> None:
            if meeting.id == broken.id:
                raise ValueError("oops")
            original(meeting, now)

        with (
            mock.patch("zerver.actions.meetings.send_meeting_reminders", side_effect=send),
            self.assertLogs(level="ERROR") as logs,
        ):
            self.assertEqual(self.run_worker(), 2)
        self.assertIn(f"Reminder for meeting {broken.id} failed", logs.output[0])
        self.assert_length(self.get_reminders(self.invitee), 1)

        # Even when moving on fails, the worker must not retry in a tight loop.
        meeting = self.create_meeting(start_time=TOMORROW + timedelta(hours=1), repeat="daily")
        self.clock.move_to(TOMORROW + timedelta(hours=6))
        with (
            mock.patch(
                "zerver.actions.meetings.move_to_next_occurrence", side_effect=ValueError("oops")
            ),
            self.assertLogs(level="ERROR"),
        ):
            self.assertEqual(self.run_worker(), 1)
        meeting.refresh_from_db()
        self.assertEqual(meeting.next_action_at, TOMORROW + timedelta(hours=7))


class NextOccurrenceTest(ZulipTestCase):
    def occurrences(self, start: str, repeat: str, timezone_name: str, count: int) -> list[str]:
        start_time = datetime.fromisoformat(start)
        meeting = Meeting(
            start_time=start_time,
            repeat=repeat,
            timezone=timezone_name,
            repeat_day=start_time.day,
        )
        result = []
        for _ in range(count):
            meeting.start_time = get_next_occurrence(meeting, meeting.start_time)
            result.append(re.sub(r":00\+00:00$", "", meeting.start_time.isoformat()))
        return result

    def test_repeats(self) -> None:
        # 2027-01-07 is a Thursday.
        self.assertEqual(
            self.occurrences("2027-01-07T04:30+00:00", "weekdays", "Asia/Kolkata", 3),
            ["2027-01-08T04:30", "2027-01-11T04:30", "2027-01-12T04:30"],
        )
        self.assertEqual(
            self.occurrences("2027-01-07T04:30+00:00", "weekly", "Asia/Kolkata", 2),
            ["2027-01-14T04:30", "2027-01-21T04:30"],
        )

    def test_weekdays_use_local_date(self) -> None:
        # Sunday evening in UTC is already Monday in India.
        self.assertEqual(
            self.occurrences("2027-01-07T20:00+00:00", "weekdays", "Asia/Kolkata", 2),
            ["2027-01-10T20:00", "2027-01-11T20:00"],
        )

    def test_monthly_returns_to_the_31st(self) -> None:
        self.assertEqual(
            self.occurrences("2027-10-31T10:00+00:00", "monthly", "UTC", 5),
            [
                "2027-11-30T10:00",
                "2027-12-31T10:00",
                "2028-01-31T10:00",
                "2028-02-29T10:00",
                "2028-03-31T10:00",
            ],
        )

    def test_local_time_is_kept_across_daylight_saving_time(self) -> None:
        # Clocks in Paris go forward on 2027-03-28.
        self.assertEqual(
            self.occurrences("2027-03-27T09:00+00:00", "daily", "Europe/Paris", 2),
            ["2027-03-28T08:00", "2027-03-29T08:00"],
        )
