import django.db.models.deletion
import django.utils.timezone
from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):
    dependencies = [
        ("zerver", "0828_stream_is_broadcast"),
    ]

    operations = [
        migrations.CreateModel(
            name="Meeting",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True, primary_key=True, serialize=False, verbose_name="ID"
                    ),
                ),
                ("title", models.TextField()),
                ("description", models.TextField(default="")),
                ("is_video", models.BooleanField(default=True)),
                (
                    "status",
                    models.TextField(
                        choices=[
                            ("scheduled", "scheduled"),
                            ("canceled", "canceled"),
                            ("ended", "ended"),
                        ],
                        default="scheduled",
                    ),
                ),
                ("start_time", models.DateTimeField(db_index=True)),
                ("duration_minutes", models.PositiveIntegerField()),
                (
                    "repeat",
                    models.TextField(
                        choices=[
                            ("never", "never"),
                            ("daily", "daily"),
                            ("weekdays", "weekdays"),
                            ("weekly", "weekly"),
                            ("monthly", "monthly"),
                        ],
                        default="never",
                    ),
                ),
                ("timezone", models.TextField()),
                ("repeat_day", models.PositiveSmallIntegerField()),
                ("room", models.TextField()),
                ("next_action_at", models.DateTimeField(db_index=True, null=True)),
                ("date_created", models.DateTimeField(default=django.utils.timezone.now)),
                (
                    "organizer",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
                (
                    "realm",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to="zerver.realm"
                    ),
                ),
                (
                    "stream",
                    models.ForeignKey(
                        null=True, on_delete=django.db.models.deletion.CASCADE, to="zerver.stream"
                    ),
                ),
            ],
        ),
        migrations.CreateModel(
            name="MeetingInvitee",
            fields=[
                (
                    "id",
                    models.BigAutoField(
                        auto_created=True, primary_key=True, serialize=False, verbose_name="ID"
                    ),
                ),
                (
                    "response",
                    models.TextField(
                        choices=[
                            ("pending", "pending"),
                            ("accepted", "accepted"),
                            ("maybe", "maybe"),
                            ("declined", "declined"),
                        ],
                        default="pending",
                    ),
                ),
                ("invited_directly", models.BooleanField()),
                (
                    "meeting",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to="zerver.meeting"
                    ),
                ),
                (
                    "user_profile",
                    models.ForeignKey(
                        on_delete=django.db.models.deletion.CASCADE, to=settings.AUTH_USER_MODEL
                    ),
                ),
            ],
            options={
                "unique_together": {("meeting", "user_profile")},
            },
        ),
    ]
