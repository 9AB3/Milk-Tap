import hashlib
import logging
import re
import secrets
import time
from contextlib import asynccontextmanager
from threading import Lock
from uuid import uuid4

from cryptography.fernet import InvalidToken
from fastapi import FastAPI, HTTPException, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from sqlalchemy import delete, select
from sqlalchemy.engine import Engine
from sqlalchemy.exc import SQLAlchemyError
from sqlalchemy.orm import Session

from .apple import Apple, AppleUnavailable, InvalidLogin
from .database import Account, Challenge, DeviceSession, Record
from .schemas import AppleLogin, Batch, CanonicalRecord, Credentials, Snapshot
from .vault import Vault

CHALLENGE_LIFETIME = 600
SESSION_LIFETIME = 90 * 86400
DELETION_FRESHNESS = 900
MAX_BODY_BYTES = 3 * 1024 * 1024
logger = logging.getLogger(__name__)


def digest(secret: str) -> str:
    return hashlib.sha256(secret.encode()).hexdigest()


def unauthorized() -> HTTPException:
    return HTTPException(status_code=401, detail="Please sign in again.")


def authenticated(db: Session, request: Request) -> tuple[Account, DeviceSession]:
    match = re.fullmatch(
        r"Bearer ([a-zA-Z0-9_-]{43})", request.headers.get("Authorization", "")
    )
    if not match:
        raise unauthorized()
    key = digest(match.group(1))
    owner_id = db.scalar(
        select(DeviceSession.account_id).where(DeviceSession.digest == key)
    )
    if owner_id is None:
        raise unauthorized()
    # Lock the owner before reading versions, including for previously unseen feeds.
    # Recheck the session after the lock in case another transaction signed out.
    account = db.get(Account, owner_id, with_for_update=True)
    session = db.get(DeviceSession, key)
    if not account or not session or session.expires_at <= int(time.time()):
        raise unauthorized()
    return account, session


class AuthLimit:
    """Bound outstanding nonces and Apple calls per worker, without retaining IPs."""

    def __init__(self) -> None:
        self._window = 0
        self._count = 0
        self._lock = Lock()

    def check(self):
        with self._lock:
            window = int(time.monotonic()) // 60
            if self._window != window:
                self._window, self._count = window, 0
            self._count += 1
            if self._count > 240:
                raise HTTPException(
                    429, "Please try again shortly.", headers={"Retry-After": "60"}
                )


def create_app(engine: Engine, apple: Apple, vault: Vault) -> FastAPI:
    @asynccontextmanager
    async def lifespan(app: FastAPI):
        yield
        apple.http.close()
        engine.dispose()

    app = FastAPI(docs_url=None, redoc_url=None, openapi_url=None, lifespan=lifespan)
    auth_limit = AuthLimit()

    @app.middleware("http")
    async def protect(request: Request, call_next):
        # The native client uses fixed-size Data uploads. Reject streaming bodies
        # before FastAPI buffers a potentially unbounded JSON request.
        if request.method == "POST":
            length = request.headers.get("Content-Length", "")
            if (
                not length.isascii()
                or not length.isdigit()
                or "transfer-encoding" in request.headers
            ):
                return Response(status_code=411)
            if len(length) > 9 or int(length) > MAX_BODY_BYTES:
                return Response(status_code=413)
        try:
            result = await call_next(request)
        except Exception as exc:
            # Never log request values, JWTs, HTTP response bodies or SQL parameters.
            logger.error("Request failed (%s)", type(exc).__name__)
            result = JSONResponse(
                status_code=500, content={"detail": "Request failed."}
            )
        result.headers["Cache-Control"] = "no-store"
        result.headers["Strict-Transport-Security"] = "max-age=31536000"
        result.headers["X-Content-Type-Options"] = "nosniff"
        return result

    @app.exception_handler(RequestValidationError)
    async def invalid_request(request: Request, exc: RequestValidationError):
        # FastAPI's normal response includes the submitted values.
        return JSONResponse(status_code=422, content={"detail": "Invalid request."})

    @app.exception_handler(InvalidLogin)
    async def invalid_login(request: Request, exc: InvalidLogin):
        return JSONResponse(
            status_code=401, content={"detail": "Please sign in again."}
        )

    @app.exception_handler(SQLAlchemyError)
    @app.exception_handler(InvalidToken)
    @app.exception_handler(AppleUnavailable)
    async def unavailable(request: Request, exc: Exception):
        logger.warning("Dependency unavailable (%s)", type(exc).__name__)
        return JSONResponse(
            status_code=503, content={"detail": "Service temporarily unavailable."}
        )

    @app.get("/healthz")
    def health():
        with Session(engine) as db:
            db.execute(select(Account.id).limit(1))
        return {"status": "ok"}

    @app.get("/v1/auth/challenge")
    def issue_challenge():
        auth_limit.check()
        now = int(time.time())
        nonce = secrets.token_urlsafe(32)
        with Session(engine) as db, db.begin():
            db.execute(delete(Challenge).where(Challenge.expires_at <= now))
            db.add(Challenge(digest=digest(nonce), expires_at=now + CHALLENGE_LIFETIME))
        return {"nonce": nonce}

    @app.post("/v1/auth/apple")
    def sign_in(login: AppleLogin) -> Credentials:
        auth_limit.check()
        with Session(engine) as db, db.begin():
            used = db.execute(
                delete(Challenge).where(
                    Challenge.digest == digest(login.nonce),
                    Challenge.expires_at > int(time.time()),
                )
            ).rowcount
            if used != 1:
                raise unauthorized()
        # The nonce is spent even when verification fails. Never hold a
        # database connection while Apple issues a new login.
        subject, refresh = apple.authenticate(login)
        subject_digest = digest(subject)
        now = int(time.time())
        token = secrets.token_urlsafe(32)
        with Session(engine) as db, db.begin():
            db.execute(delete(DeviceSession).where(DeviceSession.expires_at <= now))
            # A phone with existing bound history is returning, never registering.
            # A lost deletion response must not create a replacement account.
            if login.expectedAccountID is None:
                # Concurrent registrations may race on the unique Apple subject.
                # INSERT ... ON CONFLICT followed by a row lock handles first use.
                if engine.dialect.name == "postgresql":
                    from sqlalchemy.dialects.postgresql import insert
                else:
                    from sqlalchemy.dialects.sqlite import insert
                account_id = uuid4()
                db.execute(
                    insert(Account)
                    .values(
                        id=account_id,
                        subject_digest=subject_digest,
                        refresh_token=vault.seal_refresh(account_id, refresh),
                    )
                    .on_conflict_do_nothing(index_elements=[Account.subject_digest])
                )
            account = db.scalars(
                select(Account)
                .where(Account.subject_digest == subject_digest)
                .with_for_update()
            ).one_or_none()
            if account is None or (
                login.expectedAccountID is not None
                and account.id != login.expectedAccountID
            ):
                raise HTTPException(409, "This history has no matching account.")
            account.refresh_token = vault.seal_refresh(account.id, refresh)
            db.add(
                DeviceSession(
                    digest=digest(token),
                    account_id=account.id,
                    issued_at=now,
                    expires_at=now + SESSION_LIFETIME,
                )
            )
            return Credentials(accountID=account.id, token=token)

    @app.delete("/v1/session", status_code=204)
    def sign_out(request: Request) -> Response:
        with Session(engine) as db, db.begin():
            _, session = authenticated(db, request)
            db.delete(session)
        return Response(status_code=204)

    @app.delete("/v1/account", status_code=204)
    def delete_account(request: Request) -> Response:
        with Session(engine) as db, db.begin():
            account, session = authenticated(db, request)
            if int(time.time()) - session.issued_at >= DELETION_FRESHNESS:
                raise HTTPException(403, "Sign in again to confirm deletion.")
            # On Apple failure the transaction rolls back and deletion is retryable.
            apple.revoke(vault.open_refresh(account.id, account.refresh_token))
            db.delete(account)
        return Response(status_code=204)

    @app.post("/v1/sync")
    def sync(batch: Batch, request: Request) -> Snapshot:
        with Session(engine) as db, db.begin():
            account, _ = authenticated(db, request)
            records = {
                row.id: row
                for row in db.scalars(
                    select(Record)
                    .where(Record.account_id == account.id)
                    .order_by(Record.id)
                )
            }
            for change in batch.changes:
                row = records.get(change.id)
                if row is None:
                    if change.baseVersion != 0:
                        continue
                    row = Record(account_id=account.id, id=change.id, version=0)
                    records[change.id] = row
                    db.add(row)
                elif (
                    row.mutation_id == change.mutationID
                    or row.version != change.baseVersion
                ):
                    # Duplicate or stale. The canonical version is returned below.
                    continue
                row.version += 1
                row.mutation_id = change.mutationID
                row.segments = vault.seal_segments(account.id, row.id, change.segments)
            return Snapshot(
                records=[
                    CanonicalRecord(
                        id=row.id,
                        mutationID=row.mutation_id,
                        version=row.version,
                        segments=vault.open_segments(account.id, row.id, row.segments),
                    )
                    for row in records.values()
                ]
            )

    return app
