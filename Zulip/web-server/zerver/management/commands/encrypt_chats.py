import base64
import os
import secrets
import socket
from argparse import ArgumentParser
from collections.abc import Iterator
from typing import Any

from django.apps import apps
from django.conf import settings
from django.core.management.base import CommandError
from django.db import connection, transaction
from psycopg2.sql import SQL, Identifier, Literal
from typing_extensions import override

from zerver.lib import chat_crypto
from zerver.lib.management import ZulipBaseCommand
from zerver.lib.upload.local import encrypt_stored_file
from zerver.models.encrypted_fields import EncryptedEditHistoryField, EncryptedTextField

BATCH = 500


def protected_columns() -> Iterator[tuple[str, EncryptedTextField]]:
    for model in apps.get_app_config("zerver").get_models():
        for field in model._meta.concrete_fields:
            if isinstance(field, EncryptedTextField):
                yield model._meta.db_table, field


def where(field: EncryptedTextField, *, encrypted: bool) -> SQL:
    column = Identifier(field.column)
    prefix = Literal(chat_crypto.TEXT_PREFIX)
    if isinstance(field, EncryptedEditHistoryField):
        if encrypted:
            return SQL("strpos({}, {}) > 0").format(column, prefix)
        return SQL("strpos({}, '\"prev_content\"') > 0 AND strpos({}, {}) = 0").format(
            column, column, prefix
        )
    if encrypted:
        return SQL("starts_with({}, {})").format(column, prefix)
    return SQL("{} IS NOT NULL AND NOT starts_with({}, {})").format(column, column, prefix)


class Command(ZulipBaseCommand):
    help = "Create the chat keys if needed, and encrypt everything stored so far."

    @override
    def add_arguments(self, parser: ArgumentParser) -> None:
        parser.add_argument("--check", action="store_true", help="Only report; change nothing")

    def count(self, *, encrypted: bool) -> int:
        total = 0
        with connection.cursor() as cursor:
            for table, field in protected_columns():
                cursor.execute(
                    SQL("SELECT count(*) FROM {} WHERE {}").format(
                        Identifier(table), where(field, encrypted=encrypted)
                    )
                )
                total += cursor.fetchone()[0]
        return total

    def upload_files(self) -> Iterator[str]:
        assert settings.LOCAL_FILES_DIR is not None
        for directory, _dirs, files in os.walk(settings.LOCAL_FILES_DIR):
            for name in files:
                # tusd needs to read its own .info metadata files.
                if not name.endswith((".info", ".lock")):
                    yield os.path.relpath(os.path.join(directory, name), settings.LOCAL_FILES_DIR)

    def readable_files(self) -> int:
        assert settings.LOCAL_FILES_DIR is not None
        total = 0
        for path in self.upload_files():
            with open(os.path.join(settings.LOCAL_FILES_DIR, path), "rb") as f:
                magic = f.read(len(chat_crypto.FILE_MAGIC))
            total += magic != chat_crypto.FILE_MAGIC
        return total

    def readable_search_rows(self) -> int:
        with connection.cursor() as cursor:
            if not self.has_pgroonga(cursor):
                return 0
            cursor.execute("SELECT count(*) FROM zerver_message WHERE search_pgroonga IS NOT NULL")
            return cursor.fetchone()[0]

    def has_pgroonga(self, cursor: Any) -> bool:
        cursor.execute(
            "SELECT 1 FROM information_schema.columns"
            " WHERE table_name = 'zerver_message' AND column_name = 'search_pgroonga'"
        )
        return cursor.fetchone() is not None

    def create_keys(self) -> None:
        if self.count(encrypted=True):
            raise CommandError(
                "Chats are already encrypted but the keys are missing. Restore your key backup."
            )
        assert settings.CHAT_KEYS_DIR is not None
        os.makedirs(settings.CHAT_KEYS_DIR, mode=0o700, exist_ok=True)
        os.chmod(settings.CHAT_KEYS_DIR, 0o700)
        for path in chat_crypto.key_paths():
            descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
            with os.fdopen(descriptor, "w") as f:
                f.write(base64.b64encode(secrets.token_bytes(32)).decode() + "\n")
        self.stdout.write(f"New keys created in {settings.CHAT_KEYS_DIR}. Back them up offline.")

    @override
    def handle(self, *args: Any, **options: Any) -> None:
        if not settings.CHAT_KEYS_DIR or not settings.LOCAL_FILES_DIR:
            raise CommandError("Set CHAT_KEYS_DIR and use local uploads first.")
        if not options["check"]:
            if not chat_crypto.encryption_enabled():
                with socket.socket() as probe:
                    if probe.connect_ex(("127.0.0.1", 9992)) == 0:
                        raise CommandError("Stop the server before switching encryption on.")
                self.create_keys()
            self.convert()
        readable = self.count(encrypted=False)
        files = self.readable_files()
        search = self.readable_search_rows()
        self.stdout.write(
            f"Encrypted values: {self.count(encrypted=True)}. Still readable: "
            f"{readable} values, {files} files, {search} search rows."
        )
        if not options["check"] and (readable or files or search):
            raise CommandError("Some data is still readable.")

    def convert(self) -> None:
        changed = set()
        for table, field in protected_columns():
            while True:
                with transaction.atomic(durable=True), connection.cursor() as cursor:
                    cursor.execute(
                        SQL(
                            "SELECT id, {} FROM {} WHERE {} ORDER BY id LIMIT {} FOR UPDATE"
                        ).format(
                            Identifier(field.column),
                            Identifier(table),
                            where(field, encrypted=False),
                            Literal(BATCH),
                        )
                    )
                    rows = cursor.fetchall()
                    for row_id, value in rows:
                        cursor.execute(
                            SQL("UPDATE {} SET {} = %s WHERE id = %s").format(
                                Identifier(table), Identifier(field.column)
                            ),
                            [field.encrypt(value), row_id],
                        )
                if not rows:
                    break
                changed.add(table)

        with connection.cursor() as cursor:
            if self.has_pgroonga(cursor):
                cursor.execute(
                    "UPDATE zerver_message SET search_pgroonga = NULL"
                    " WHERE search_pgroonga IS NOT NULL"
                )
                if cursor.rowcount:
                    changed.add("zerver_message")
        if "zerver_message" in changed:
            self.rebuild_search()

        for path in self.upload_files():
            encrypt_stored_file(path)

        # Updated rows leave their old readable versions in the table files
        # until the table is rewritten.
        with connection.cursor() as cursor:
            for table in sorted(changed):
                cursor.execute(SQL("VACUUM FULL {}").format(Identifier(table)))

    def rebuild_search(self) -> None:
        last_id = 0
        while True:
            with transaction.atomic(durable=True), connection.cursor() as cursor:
                cursor.execute(
                    "SELECT id, subject, rendered_content FROM zerver_message"
                    " WHERE id > %s ORDER BY id LIMIT %s",
                    [last_id, BATCH],
                )
                rows = cursor.fetchall()
                for row_id, subject, rendered in rows:
                    tokens = chat_crypto.index_tokens(
                        subject, chat_crypto.decrypt_text(rendered or "")
                    )
                    cursor.execute(
                        "UPDATE zerver_message SET search_tsvector = array_to_tsvector(%s::text[])"
                        " WHERE id = %s",
                        [tokens, row_id],
                    )
            if not rows:
                return
            last_id = rows[-1][0]
