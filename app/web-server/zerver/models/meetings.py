from django.db import models
from django.db.models import CASCADE
from django.utils.timezone import now as timezone_now

from zerver.models.encrypted_fields import EncryptedTextField
from zerver.models.realms import Realm
from zerver.models.streams import Stream
from zerver.models.users import UserProfile


class Meeting(models.Model):
    """A video or voice meeting that people are invited to.

    The organizer, the directly invited users, and the current
    subscribers of `stream` can see and join it.
    """

    MAX_TITLE_LENGTH = 100
    MAX_DESCRIPTION_LENGTH = 2000
    MAX_DURATION_MINUTES = 8 * 60
    MAX_DIRECT_INVITEES = 100

    REPEAT_NEVER = "never"
    REPEAT_DAILY = "daily"
    REPEAT_WEEKDAYS = "weekdays"
    REPEAT_WEEKLY = "weekly"
    REPEAT_MONTHLY = "monthly"
    REPEAT_CHOICES = [
        (value, value)
        for value in (REPEAT_NEVER, REPEAT_DAILY, REPEAT_WEEKDAYS, REPEAT_WEEKLY, REPEAT_MONTHLY)
    ]

    STATUS_SCHEDULED = "scheduled"
    STATUS_CANCELED = "canceled"
    STATUS_ENDED = "ended"
    STATUS_CHOICES = [(value, value) for value in (STATUS_SCHEDULED, STATUS_CANCELED, STATUS_ENDED)]

    realm = models.ForeignKey(Realm, on_delete=CASCADE)
    organizer = models.ForeignKey(UserProfile, on_delete=CASCADE)
    # A group whose members are all invited, including those who join it later.
    stream = models.ForeignKey(Stream, null=True, on_delete=CASCADE)

    title = EncryptedTextField()
    description = EncryptedTextField(default="")
    is_video = models.BooleanField(default=True)
    status = models.TextField(choices=STATUS_CHOICES, default=STATUS_SCHEDULED)

    # A repeating meeting is one row that always holds its next occurrence, so
    # links to it stay valid. Finished occurrences are kept as separate rows.
    start_time = models.DateTimeField(db_index=True)
    duration_minutes = models.PositiveIntegerField()
    repeat = models.TextField(choices=REPEAT_CHOICES, default=REPEAT_NEVER)
    # The organizer's time zone, so that a repeating meeting keeps its local
    # time when daylight saving time starts or ends.
    timezone = models.TextField()
    # For monthly meetings. A meeting on the 31st is on the last day of
    # shorter months, and then on the 31st again.
    repeat_day = models.PositiveSmallIntegerField()

    # The unguessable room name on the call server. It is only given to a user
    # who is joining.
    room = EncryptedTextField()

    # When the deliver_scheduled_messages worker next has something to do for
    # this meeting: send a reminder, or move on to the next occurrence.
    next_action_at = models.DateTimeField(null=True, db_index=True)

    date_created = models.DateTimeField(default=timezone_now)


class MeetingInvitee(models.Model):
    RESPONSE_PENDING = "pending"
    RESPONSE_ACCEPTED = "accepted"
    RESPONSE_MAYBE = "maybe"
    RESPONSE_DECLINED = "declined"
    RESPONSE_CHOICES = [
        (value, value)
        for value in (RESPONSE_PENDING, RESPONSE_ACCEPTED, RESPONSE_MAYBE, RESPONSE_DECLINED)
    ]

    meeting = models.ForeignKey(Meeting, on_delete=CASCADE)
    user_profile = models.ForeignKey(UserProfile, on_delete=CASCADE)
    response = models.TextField(choices=RESPONSE_CHOICES, default=RESPONSE_PENDING)
    # False for a member of the meeting's group who has responded. Their
    # access to the meeting comes from the group.
    invited_directly = models.BooleanField()

    class Meta:
        unique_together = ("meeting", "user_profile")
