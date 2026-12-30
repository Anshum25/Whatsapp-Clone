"""At-rest encryption for NIVASKY chats.

Every protected value is encrypted twice, with two independent keys and two
different ciphers: AES-256-GCM first, then ChaCha20-Poly1305. The keys live in
two files outside the database, so a copy of the database alone is unreadable.

The server holds both keys while it runs, so this is not end-to-end encryption.

This module must not import Django models: the search indexer uses it too.
"""

import base64
import hashlib
import hmac
import html
import os
import re
import stat
import unicodedata
from functools import lru_cache

import orjson
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM, ChaCha20Poly1305
from cryptography.hazmat.primitives.hashes import SHA256
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from django.conf import settings

KEY_FILES = ("layer1.key", "layer2.key")
TEXT_PREFIX = "$nivasky1$"
FILE_MAGIC = b"NIVASKY-ENC1\x00"
NONCE = 12
HISTORY_SECRETS = ("prev_content", "prev_rendered_content")


class ChatEncryptionError(Exception):
    pass


def key_paths() -> list[str]:
    return [os.path.join(settings.CHAT_KEYS_DIR, name) for name in KEY_FILES]


def encryption_enabled() -> bool:
    """False only before the keys are first created; half a key pair is an error."""
    if not settings.CHAT_KEYS_DIR:
        return False
    present = [os.path.exists(path) for path in key_paths()]
    if any(present) and not all(present):
        raise ChatEncryptionError("One of the two chat key files is missing.")
    return all(present)


@lru_cache(maxsize=4)
def _load(paths: tuple[str, ...]) -> tuple[AESGCM, ChaCha20Poly1305, bytes]:
    keys = []
    for path in paths:
        if stat.S_IMODE(os.stat(path).st_mode) & 0o077:
            raise ChatEncryptionError(f"{path} must be readable only by the server user.")
        with open(path) as f:
            key = base64.b64decode(f.read().strip(), validate=True)
        if len(key) != 32:
            raise ChatEncryptionError(f"{path} is not a valid key.")
        keys.append(key)
    if hmac.compare_digest(*keys):
        raise ChatEncryptionError("The two chat keys must be different.")
    index_key = HKDF(SHA256(), 32, None, b"nivasky search index").derive(keys[0] + keys[1])
    return AESGCM(keys[0]), ChaCha20Poly1305(keys[1]), index_key


def _keys() -> tuple[AESGCM, ChaCha20Poly1305, bytes]:
    if not encryption_enabled():
        raise ChatEncryptionError("Chat keys are not available.")
    return _load(tuple(key_paths()))


def _seal(data: bytes, purpose: bytes) -> bytes:
    inner_cipher, outer_cipher, _index = _keys()
    nonce = os.urandom(NONCE)
    inner = nonce + inner_cipher.encrypt(nonce, data, purpose)
    nonce = os.urandom(NONCE)
    return nonce + outer_cipher.encrypt(nonce, inner, purpose)


def _open(data: bytes, purpose: bytes) -> bytes:
    inner_cipher, outer_cipher, _index = _keys()
    try:
        inner = outer_cipher.decrypt(data[:NONCE], data[NONCE:], purpose)
        return inner_cipher.decrypt(inner[:NONCE], inner[NONCE:], purpose)
    except InvalidTag:
        raise ChatEncryptionError("Protected data is damaged or was made with other keys.")


def encrypt_text(value: str) -> str:
    if not encryption_enabled():
        return value
    return TEXT_PREFIX + base64.b64encode(_seal(value.encode(), b"text")).decode()


def decrypt_text(value: str) -> str:
    # Rows written before encryption was switched on have no prefix.
    if not value.startswith(TEXT_PREFIX):
        return value
    return _open(base64.b64decode(value[len(TEXT_PREFIX) :]), b"text").decode()


def encrypt_file(data: bytes) -> bytes:
    if not encryption_enabled():
        return data
    return FILE_MAGIC + _seal(data, b"file")


def decrypt_file(data: bytes) -> bytes:
    if not data.startswith(FILE_MAGIC):
        return data
    return _open(data[len(FILE_MAGIC) :], b"file")


def encrypt_history_event(event: dict[str, object]) -> dict[str, object]:
    return {
        key: encrypt_text(value) if key in HISTORY_SECRETS and isinstance(value, str) else value
        for key, value in event.items()
    }


def map_history(value: str, *, encrypt: bool) -> str:
    """Only old message text is secret; the rest stays JSON the database can append to."""
    events = orjson.loads(value)
    for event in events:
        for key in HISTORY_SECRETS:
            if isinstance(event.get(key), str):
                plain = decrypt_text(event[key])
                event[key] = encrypt_text(plain) if encrypt else plain
    return orjson.dumps(events).decode()


def words(text: str) -> list[tuple[int, int, str]]:
    """(start, length, normalized word). Combining marks count, so Hindi works."""
    found = []
    start = None
    for i, ch in enumerate(text + " "):
        if unicodedata.category(ch)[0] in "LNM":
            if start is None:
                start = i
        elif start is not None:
            word = unicodedata.normalize("NFKC", text[start:i]).casefold()
            if len(word) > 3 and word.endswith("s") and not word.endswith("ss"):
                word = word[:-1]
            found.append((start, i - start, word))
            start = None
    return found


def blind_tokens(text: str) -> list[str]:
    """Keyed hashes, so the search index does not hold any readable words."""
    index_key = _keys()[2]
    return sorted(
        {
            hmac.new(index_key, word.encode(), hashlib.sha256).hexdigest()[:24]
            for _start, _length, word in words(text)
        }
    )


def index_tokens(topic: str, rendered_content: str) -> list[str]:
    return blind_tokens(topic + " " + html.unescape(re.sub(r"<[^>]*>", " ", rendered_content)))


def match_positions(text: str, operand: str) -> list[tuple[int, int]]:
    wanted = {word for _start, _length, word in words(operand)}
    return [(start, length) for start, length, word in words(text) if word in wanted]
