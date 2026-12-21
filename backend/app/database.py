"""Database schema and connection policy. Schema upgrades run outside the API."""

from uuid import UUID

from sqlalchemy import BigInteger, ForeignKey, String, create_engine, event
from sqlalchemy.engine import Engine, make_url
from sqlalchemy.orm import DeclarativeBase, Mapped, mapped_column


class Base(DeclarativeBase):
    pass


class Challenge(Base):
    __tablename__ = "challenges"
    digest: Mapped[str] = mapped_column(String(64), primary_key=True)
    expires_at: Mapped[int] = mapped_column(BigInteger, index=True)


class Account(Base):
    __tablename__ = "accounts"
    id: Mapped[UUID] = mapped_column(primary_key=True)
    subject_digest: Mapped[str] = mapped_column(String(64), unique=True)
    refresh_token: Mapped[bytes]


class DeviceSession(Base):
    __tablename__ = "device_sessions"
    digest: Mapped[str] = mapped_column(String(64), primary_key=True)
    account_id: Mapped[UUID] = mapped_column(
        ForeignKey("accounts.id", ondelete="CASCADE"), index=True
    )
    issued_at: Mapped[int] = mapped_column(BigInteger)
    expires_at: Mapped[int] = mapped_column(BigInteger, index=True)


class Record(Base):
    __tablename__ = "records"
    account_id: Mapped[UUID] = mapped_column(
        ForeignKey("accounts.id", ondelete="CASCADE"), primary_key=True
    )
    id: Mapped[UUID] = mapped_column(primary_key=True)
    mutation_id: Mapped[UUID]
    version: Mapped[int] = mapped_column(BigInteger)
    segments: Mapped[bytes | None]


def connect(url: str, *, testing: bool = False) -> Engine:
    uri = make_url(url)
    if testing and uri.drivername == "sqlite":
        engine = create_engine(uri, hide_parameters=True)

        @event.listens_for(engine, "connect")
        def enable_fk(connection, _):
            connection.execute("PRAGMA foreign_keys=ON")

        return engine

    if uri.drivername not in {"postgres", "postgresql", "postgresql+psycopg"}:
        raise ValueError("A PostgreSQL DATABASE_URL is required")
    uri = uri.set(drivername="postgresql+psycopg")
    if not testing:
        mode = uri.query.get("sslmode", "require")
        if mode not in ("require", "verify-ca", "verify-full"):
            raise ValueError("PostgreSQL TLS is required")
        uri = uri.update_query_dict({"sslmode": mode})
    return create_engine(
        uri,
        hide_parameters=True,
        pool_pre_ping=True,
        connect_args={"connect_timeout": 8},
    )
