from typing import Any

from django.db import models
from django.db.backends.base.base import BaseDatabaseWrapper
from typing_extensions import override

from zerver.lib.chat_crypto import decrypt_text, encrypt_text, encryption_enabled, map_history


class EncryptedTextField(models.TextField):  # type: ignore[type-arg]
    """A text column that is encrypted on the way in and decrypted on the way out."""

    @override
    def deconstruct(self) -> Any:
        # The column type is unchanged, so no schema migration is needed.
        name, _path, args, kwargs = super().deconstruct()
        return name, "django.db.models.TextField", args, kwargs

    @override
    def get_prep_value(self, value: Any) -> Any:
        value = super().get_prep_value(value)
        return self.encrypt(value) if isinstance(value, str) else value

    def from_db_value(
        self, value: str | None, expression: Any, connection: BaseDatabaseWrapper
    ) -> str | None:
        return None if value is None else self.decrypt(value)

    @override
    def get_lookup(self, lookup_name: str) -> Any:
        # Each encryption gives different bytes, so filtering on the text
        # would silently match nothing. Fail loudly instead.
        if lookup_name != "isnull" and encryption_enabled():
            return None
        return super().get_lookup(lookup_name)

    def encrypt(self, value: str) -> str:
        return encrypt_text(value)

    def decrypt(self, value: str) -> str:
        return decrypt_text(value)


class EncryptedEditHistoryField(EncryptedTextField):
    @override
    def encrypt(self, value: str) -> str:
        return map_history(value, encrypt=True)

    @override
    def decrypt(self, value: str) -> str:
        return map_history(value, encrypt=False)
