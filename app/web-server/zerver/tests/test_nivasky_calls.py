import base64
import hashlib
import hmac
from typing import Any

import orjson
from django.test import override_settings
from typing_extensions import override

from zerver.lib.redis_utils import get_redis_client
from zerver.lib.test_classes import ZulipTestCase
from zerver.models import UserProfile

STUN_URLS = ["stun:stun.example.com:3478"]
TURN_URLS = ["turn:turn.example.com:3478?transport=udp"]


class CallTest(ZulipTestCase):
    @override
    def setUp(self) -> None:
        super().setUp()
        # Calls and the limit on starting them live in Redis, which tests share.
        for name in ("hamlet", "cordelia"):
            user = self.example_user(name)
            key = f"nvcall:{user.realm_id}:user:{user.id}"
            get_redis_client().delete(key, f"{key}:pace")

    def call(self, user: UserProfile, **payload: Any) -> dict[str, Any]:
        self.login_user(user)
        payload["device"] = f"device-{user.id:08}"
        result = self.client_post(
            "/json/nivasky/calls", {"payload": orjson.dumps(payload).decode()}
        )
        return self.assert_json_success(result)

    @override_settings(CALL_STUN_URLS=STUN_URLS, CALL_TURN_URLS=[], CALL_TURN_SECRET=None)
    def test_call_between_two_people(self) -> None:
        hamlet = self.example_user("hamlet")
        cordelia = self.example_user("cordelia")

        room = self.call(hamlet, op="start", video=True, users=[cordelia.id])
        self.assertEqual(room["ice_servers"], [{"urls": STUN_URLS}])
        self.assertEqual(room["peers"], {})

        incoming = self.call(cordelia, op="sync")["incoming"]
        self.assertEqual(incoming["id"], room["id"])
        self.assertTrue(incoming["video"])

        answered = self.call(cordelia, op="answer", id=room["id"])
        self.assertEqual(answered["peers"], {str(hamlet.id): hamlet.full_name})
        self.assertEqual(answered["ice_servers"], [{"urls": STUN_URLS}])

        offer = {"type": "offer", "sdp": "v=0"}
        self.call(hamlet, op="signal", id=room["id"], peer=str(cordelia.id), description=offer)
        polled = self.call(cordelia, op="poll", id=room["id"])
        self.assertEqual(polled["signals"], {str(hamlet.id): offer})

        self.assertTrue(self.call(hamlet, op="leave", id=room["id"])["ended"])
        self.assertTrue(self.call(cordelia, op="poll", id=room["id"])["ended"])

    @override_settings(CALL_STUN_URLS=[], CALL_TURN_URLS=TURN_URLS, CALL_TURN_SECRET="secret")
    def test_turn_credentials(self) -> None:
        hamlet = self.example_user("hamlet")
        room = self.call(hamlet, op="start", users=[self.example_user("cordelia").id])
        [server] = room["ice_servers"]
        self.assertEqual(server["urls"], TURN_URLS)
        self.assertTrue(server["username"].endswith(f":{hamlet.id}"))
        self.assertEqual(
            server["credential"],
            base64.b64encode(
                hmac.new(b"secret", server["username"].encode(), hashlib.sha1).digest()
            ).decode(),
        )
