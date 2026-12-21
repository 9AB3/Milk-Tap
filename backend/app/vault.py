"""Encrypt stored feed data and Apple credentials with an external secret."""

from uuid import UUID

from cryptography.fernet import Fernet, InvalidToken
from pydantic import TypeAdapter

from .schemas import Segment

segments_json = TypeAdapter(list[Segment])


class Vault:
    def __init__(self, key: str):
        self.cipher = Fernet(key)

    def _open(self, context: str, ciphertext: bytes) -> bytes:
        clear = self.cipher.decrypt(ciphertext)
        prefix = context.encode()
        if not clear.startswith(prefix):
            raise InvalidToken()
        return clear[len(prefix) :]

    def seal_refresh(self, owner: UUID, token: str) -> bytes:
        return self.cipher.encrypt(f"apple/{owner}/{token}".encode())

    def open_refresh(self, owner: UUID, ciphertext: bytes) -> str:
        return self._open(f"apple/{owner}/", ciphertext).decode()

    def seal_segments(
        self, owner: UUID, feed: UUID, segments: list[Segment] | None
    ) -> bytes | None:
        if segments is None:
            return None
        prefix = f"feed/{owner}/{feed}/".encode()
        return self.cipher.encrypt(prefix + segments_json.dump_json(segments))

    def open_segments(
        self, owner: UUID, feed: UUID, ciphertext: bytes | None
    ) -> list[Segment] | None:
        if ciphertext is None:
            return None
        return segments_json.validate_json(
            self._open(f"feed/{owner}/{feed}/", ciphertext)
        )
