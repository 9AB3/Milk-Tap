from typing import Annotated, Literal, Self
from uuid import UUID

from pydantic import BaseModel, ConfigDict, Field, model_validator


class RequestBody(BaseModel):
    model_config = ConfigDict(extra="forbid")


class AppleLogin(RequestBody):
    expectedAccountID: UUID | None = None
    identityToken: str = Field(min_length=1, max_length=16384)
    authorizationCode: str = Field(min_length=1, max_length=4096)
    nonce: str = Field(pattern=r"^[a-zA-Z0-9_-]{43}$")


class Credentials(BaseModel):
    accountID: UUID
    token: str


Milliseconds = Annotated[int, Field(strict=True, ge=0, le=253402300799999)]


class Segment(RequestBody):
    side: Literal["left", "right"]
    start: Milliseconds
    end: Milliseconds


class Change(RequestBody):
    id: UUID
    mutationID: UUID
    baseVersion: int = Field(strict=True, ge=0, le=2**63 - 2)
    segments: list[Segment] | None = Field(min_length=1, max_length=256)

    @model_validator(mode="after")
    def check_timing(self) -> Self:
        previous = None
        for segment in self.segments or []:
            if segment.end <= segment.start:
                raise ValueError("Duration must be positive")
            if previous and (
                segment.start != previous.end or segment.side == previous.side
            ):
                raise ValueError("Segments must be contiguous and alternate sides")
            previous = segment
        return self


class Batch(RequestBody):
    changes: list[Change] = Field(max_length=100)

    @model_validator(mode="after")
    def unique_ids(self) -> Self:
        if len({entry.id for entry in self.changes}) != len(self.changes):
            raise ValueError("Duplicate feed in batch")
        return self


class CanonicalRecord(BaseModel):
    id: UUID
    mutationID: UUID
    version: int
    segments: list[Segment] | None


class Snapshot(BaseModel):
    records: list[CanonicalRecord]
