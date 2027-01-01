import base64
import os
import secrets
import sys
import tempfile
from io import StringIO
from typing import Any

import orjson
from django.conf import settings
from django.core.exceptions import FieldError
from django.core.management import call_command
from django.db import connection
from django.test import RequestFactory, override_settings
from django.views.debug import technical_500_response
from psycopg2.sql import SQL, Identifier
from typing_extensions import override

from zerver.actions.create_user import do_create_user
from zerver.actions.message_edit import check_update_message
from zerver.actions.message_send import (
    internal_send_private_message,
    internal_send_stream_message,
)
from zerver.lib import chat_crypto
from zerver.lib.message import get_raw_unread_data
from zerver.lib.test_classes import ZulipTestCase
from zerver.lib.test_helpers import get_test_image_file
from zerver.lib.zulip_update_announcements import send_zulip_update_announcements
from zerver.models import Attachment, Draft, Message
from zerver.models.realms import get_realm
from zerver.models.users import get_system_bot

SECRET = "zanzibar quarterly revenue"


def write_keys(directory: str) -> None:
    for name in chat_crypto.KEY_FILES:
        path = os.path.join(directory, name)
        with open(os.open(path, os.O_WRONLY | os.O_CREAT, 0o600), "w") as f:
            f.write(base64.b64encode(secrets.token_bytes(32)).decode())


def raw(message_id: int, column: str) -> str:
    with connection.cursor() as cursor:
        cursor.execute(
            SQL("SELECT {}::text FROM zerver_message WHERE id = %s").format(Identifier(column)),
            [message_id],
        )
        return cursor.fetchone()[0]


class ChatEncryptionTest(ZulipTestCase):
    @override
    def setUp(self) -> None:
        super().setUp()
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        write_keys(directory.name)
        override = override_settings(CHAT_KEYS_DIR=directory.name, USING_PGROONGA=False)
        override.enable()
        self.addCleanup(override.disable)

    def index(self, message_id: int) -> None:
        message = Message.objects.get(id=message_id)
        assert message.rendered_content is not None
        tokens = chat_crypto.index_tokens(message.subject, message.rendered_content)
        with connection.cursor() as cursor:
            cursor.execute(
                "UPDATE zerver_message SET search_tsvector = array_to_tsvector(%s::text[])"
                " WHERE id = %s",
                [tokens, message_id],
            )

    def test_message_is_unreadable_in_database(self) -> None:
        message_id = self.send_personal_message(
            self.example_user("hamlet"), self.example_user("iago"), SECRET
        )
        for column in ("content", "rendered_content"):
            self.assertTrue(raw(message_id, column).startswith(chat_crypto.TEXT_PREFIX))
            self.assertNotIn("zanzibar", raw(message_id, column))
        self.assertEqual(Message.objects.get(id=message_id).content, SECRET)

        self.login("iago")
        result = self.client_get(f"/json/messages/{message_id}")
        self.assertEqual(self.assert_json_success(result)["message"]["content"], f"<p>{SECRET}</p>")

    def test_two_independent_layers(self) -> None:
        sealed = chat_crypto.encrypt_text(SECRET)
        self.assertNotEqual(sealed, chat_crypto.encrypt_text(SECRET))
        layer1, layer2 = chat_crypto.key_paths()
        for path in (layer1, layer2):
            with open(path) as f:
                original = f.read()
            with open(path, "w") as f:
                f.write(base64.b64encode(secrets.token_bytes(32)).decode())
            chat_crypto._load.cache_clear()
            with self.assertRaises(chat_crypto.ChatEncryptionError):
                chat_crypto.decrypt_text(sealed)
            with open(path, "w") as f:
                f.write(original)
            chat_crypto._load.cache_clear()
        self.assertEqual(chat_crypto.decrypt_text(sealed), SECRET)
        data = bytearray(base64.b64decode(sealed.removeprefix(chat_crypto.TEXT_PREFIX)))
        data[-1] ^= 1
        with self.assertRaises(chat_crypto.ChatEncryptionError):
            chat_crypto.decrypt_text(chat_crypto.TEXT_PREFIX + base64.b64encode(data).decode())
        os.remove(layer2)
        with self.assertRaises(chat_crypto.ChatEncryptionError):
            chat_crypto.encrypt_text(SECRET)

    def test_edit_history(self) -> None:
        hamlet = self.example_user("hamlet")
        message_id = self.send_stream_message(hamlet, "Denmark", SECRET)
        for content in ("second version", "third version"):
            check_update_message(hamlet, message_id, content=content)
        self.assertNotIn("zanzibar", raw(message_id, "edit_history"))
        self.assertNotIn("second", raw(message_id, "edit_history"))
        self.login_user(hamlet)
        result = self.client_get(f"/json/messages/{message_id}/history")
        history = self.assert_json_success(result)["message_history"]
        self.assertEqual(
            [entry["content"] for entry in history], [SECRET, "second version", "third version"]
        )

    def test_search(self) -> None:
        hamlet = self.example_user("hamlet")
        message_id = self.send_stream_message(hamlet, "Denmark", SECRET)
        hindi_id = self.send_stream_message(hamlet, "Denmark", "शिव नमस्ते")
        for each in (message_id, hindi_id):
            self.index(each)
        self.assertNotIn("zanzibar", raw(message_id, "search_tsvector"))
        self.login_user(hamlet)

        def search(operand: str) -> list[dict[str, Any]]:
            result = self.client_get(
                "/json/messages",
                {
                    "anchor": "newest",
                    "num_before": 10,
                    "num_after": 0,
                    "narrow": orjson.dumps([{"operator": "search", "operand": operand}]).decode(),
                },
            )
            return self.assert_json_success(result)["messages"]

        [found] = search("Zanzibar revenues")
        self.assertEqual(found["id"], message_id)
        self.assertIn('<span class="highlight">zanzibar</span>', found["match_content"])
        self.assertEqual([m["id"] for m in search("शिव")], [hindi_id])
        self.assertEqual(search("zanzibar missingword"), [])

        result = self.client_get(
            "/json/messages/matches_narrow",
            {
                "msg_ids": orjson.dumps([message_id, hindi_id]).decode(),
                "narrow": orjson.dumps([{"operator": "search", "operand": "quarterly"}]).decode(),
            },
        )
        self.assertEqual(list(self.assert_json_success(result)["messages"]), [str(message_id)])

    def test_filtering_on_encrypted_text_is_an_error(self) -> None:
        with self.assertRaises(FieldError):
            Message.objects.filter(content="x").exists()

    def test_uploaded_file(self) -> None:
        self.login("hamlet")
        with get_test_image_file("img.png") as image:
            original = image.read()
            image.seek(0)
            result = self.client_post("/json/user_uploads", {"file": image})
        url = self.assert_json_success(result)["url"]
        path_id = Attachment.objects.latest("id").path_id
        assert settings.LOCAL_FILES_DIR is not None
        with open(os.path.join(settings.LOCAL_FILES_DIR, path_id), "rb") as f:
            stored = f.read()
        self.assertTrue(stored.startswith(chat_crypto.FILE_MAGIC))
        self.assertNotIn(original[:32], stored)
        self.assertEqual(self.client_get(url).getvalue(), original)

    def test_convert_existing_chats(self) -> None:
        hamlet = self.example_user("hamlet")
        with override_settings(CHAT_KEYS_DIR=None):
            message_id = self.send_stream_message(hamlet, "Denmark", SECRET)
            check_update_message(hamlet, message_id, content="newer text")
            draft = Draft.objects.create(
                user_profile=hamlet, topic="", content=SECRET, last_edit_time="2026-01-01T00:00Z"
            )
        self.assertEqual(raw(message_id, "content"), "newer text")
        self.assertIn(SECRET, raw(message_id, "edit_history"))

        from zerver.management.commands.encrypt_chats import Command

        command = Command(stdout=StringIO())
        self.assertGreater(command.count(encrypted=False), 0)
        # VACUUM cannot run inside a test transaction.
        with self.settings(LOCAL_FILES_DIR=settings.LOCAL_FILES_DIR):
            from unittest import mock

            with (
                mock.patch("zerver.management.commands.encrypt_chats.transaction.atomic"),
                mock.patch(
                    "zerver.management.commands.encrypt_chats.sorted",
                    return_value=[],
                    create=True,
                ),
            ):
                command.convert()
        self.assertEqual(command.count(encrypted=False), 0)
        self.assertEqual(command.readable_search_rows(), 0)
        message = Message.objects.get(id=message_id)
        self.assertEqual(message.content, "newer text")
        assert message.edit_history is not None
        self.assertEqual(orjson.loads(message.edit_history)[0]["prev_content"], SECRET)
        draft.refresh_from_db()
        self.assertEqual(draft.content, SECRET)


class CompanyControlsTest(ZulipTestCase):
    def test_only_admins_add_users_and_reset_passwords(self) -> None:
        new_user = {
            "email": "new@zulip.com",
            "full_name": "New User",
            "password": "8fKq2vTzPw9mXr4L",
        }
        self.login("hamlet")
        cordelia = self.example_user("cordelia")
        url = f"/json/users/{cordelia.id}/password"
        self.assert_json_error(
            self.client_post("/json/users", new_user), "Must be an organization administrator"
        )
        self.assert_json_error(
            self.client_post(url, {"password": "8fKq2vTzPw9mXr4L"}),
            "Must be an organization administrator",
        )

        self.login("iago")
        self.assert_json_success(self.client_post("/json/users", new_user))
        old_key = cordelia.api_key
        self.assert_json_success(self.client_post(url, {"password": "8fKq2vTzPw9mXr4L"}))
        cordelia.refresh_from_db()
        self.assertTrue(cordelia.check_password("8fKq2vTzPw9mXr4L"))
        self.assertNotEqual(cordelia.api_key, old_key)
        owner = self.example_user("desdemona")
        self.assert_json_error(
            self.client_post(f"/json/users/{owner.id}/password", {"password": "8fKq2vTzPw9mXr4L"}),
            "Must be an organization owner",
        )

    def test_members_cannot_create_channels(self) -> None:
        call_command("secure_realm", "-r", "zulip", stdout=StringIO())
        realm = get_realm("zulip")
        self.assertTrue(realm.invite_required)
        self.assertFalse(self.example_user("hamlet").can_create_public_streams(realm))
        self.assertFalse(self.example_user("hamlet").can_create_private_streams(realm))
        self.assertTrue(self.example_user("iago").can_create_public_streams(realm))
        self.assertFalse(self.example_user("hamlet").can_invite_users_by_email(realm))

    @override_settings(LOCKDOWN=True)
    def test_lockdown(self) -> None:
        call_command("secure_realm", "-r", "zulip", "--name", "NIVASKY", stdout=StringIO())
        for path in (
            "/devlogin/",
            "/register/",
            "/new/",
            "/help/",
            "/devtools/",
            "/emails/",
        ):
            result = self.client_get(path)
            self.assertEqual((result.status_code, result["Location"]), (302, "/"))
        for path in (
            "/api/",
            "/api/v1/dev_list_users",
            "/api/v1/external/github",
            "/json/realm/import/status/x",
        ):
            self.assertEqual(self.client_get(path).status_code, 404)
        result = self.client_get("/login/")
        self.assertEqual(result.status_code, 200)
        self.assertEqual(result["X-Frame-Options"], "DENY")
        self.assertIn("NIVASKY", result.content.decode())
        self.assertNotIn("Zulip", result.content.decode())

    @override_settings(LOCKDOWN=True)
    def test_no_product_tour(self) -> None:
        realm = get_realm("zulip")
        iago = self.example_user("iago")
        hamlet = self.example_user("hamlet")
        welcome_bot = get_system_bot(settings.WELCOME_BOT, realm.id)
        notification_bot = get_system_bot(settings.NOTIFICATION_BOT, realm.id)
        stream = self.subscribe(hamlet, "Company")
        self.subscribe(iago, "Company")
        notice = internal_send_stream_message(notification_bot, stream, "updates", "Iago joined")
        for sender, topic in (
            (welcome_bot, "greetings"),
            (notification_bot, "NIVASKY updates"),
            (notification_bot, "Zulip updates"),
        ):
            internal_send_stream_message(sender, stream, topic, "See the [guide](/help/)")
        internal_send_private_message(welcome_bot, hamlet, "See the [guide](/help/)")
        hello_id = self.send_stream_message(iago, "Company", "Hello")

        self.login_user(hamlet)
        messages = [
            message
            for message in self.get_messages(num_before=100)
            if message["display_recipient"] == "Company"
        ]
        self.assertEqual([message["id"] for message in messages][-2:], [notice, hello_id])
        for message in self.get_messages(num_before=100):
            self.assertNotIn("guide", message["content"])
        unread_ids = get_raw_unread_data(hamlet)["stream_dict"].keys()
        self.assertLessEqual({notice, hello_id}, unread_ids)
        self.assertEqual(
            Message.objects.filter(id__in=unread_ids, sender=welcome_bot).count(), 0
        )

        # Nothing new of the kind is sent.
        last_id = self.get_last_message().id
        do_create_user("new@zulip.com", "password", realm, "New person", acting_user=iago)
        send_zulip_update_announcements(skip_delay=True)
        self.assertFalse(
            Message.objects.filter(id__gt=last_id, sender=welcome_bot).exists()
        )
        self.assertFalse(Message.objects.filter(id__gt=last_id, content__contains="/help/").exists())

    @override_settings(LOCKDOWN=True)
    def test_android_download(self) -> None:
        url = "/downloads/android/"
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "NIVASKY.apk")
            with self.settings(ANDROID_APK_PATH=path):
                result = self.client_get(url)
                self.assertEqual(
                    (result.status_code, result["Location"]), (302, f"/login/?next={url}")
                )
                self.login("hamlet")
                self.assertEqual(self.client_get(url).status_code, 404)
                with open(path, "wb") as f:
                    f.write(b"signed app")
                result = self.client_get(url)
                self.assertEqual(result.getvalue(), b"signed app")
                self.assertEqual(
                    result["Content-Type"], "application/vnd.android.package-archive"
                )

    @override_settings(LOCKDOWN=True, REALM_HOSTS={"zulip": "192.0.2.10:9991"})
    def test_canonical_host(self) -> None:
        result = self.client_get("/login/", HTTP_HOST="localhost:9991")
        self.assertEqual((result.status_code, result["Location"]), (302, "http://192.0.2.10:9991/"))
        with self.settings(ALLOWED_HOSTS=["192.0.2.10"]):
            result = self.client_get("/login/", HTTP_HOST="192.0.2.10:9991")
            self.assertEqual(result.status_code, 200)

    @override_settings(
        DEBUG=True,
        DEFAULT_EXCEPTION_REPORTER="zerver.lib.lockdown.PrivateExceptionReporter",
    )
    def test_error_pages_are_private(self) -> None:
        request = RequestFactory().get("/")
        try:
            secret_chat_text = "salary list"
            raise ValueError(secret_chat_text)
        except ValueError:
            response = technical_500_response(request, *sys.exc_info())
        self.assertEqual(response.status_code, 500)
        self.assertNotIn(b"salary", response.content)
        self.assertNotIn(b"ValueError", response.content)
