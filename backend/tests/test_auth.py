import time

import pytest
from sqlalchemy import func, select, update
from sqlalchemy.orm import Session

from app.api import DELETION_FRESHNESS, digest
from app.database import Account, Challenge, DeviceSession, Record, connect
from app.migrate import upgrade


def test_health_and_migration_repeat(db, client):
    upgrade(db)
    response = client.get("/healthz")
    assert response.json() == {"status": "ok"}
    assert response.headers["cache-control"] == "no-store"
    assert client.get("/openapi.json").status_code == 404


def test_production_enforces_postgres_tls():
    with pytest.raises(ValueError):
        connect("sqlite://")
    with pytest.raises(ValueError):
        connect("postgresql://localhost/test?sslmode=disable")
    assert connect("postgres://localhost/test").url.query["sslmode"] == "require"
    assert (
        connect("postgresql://localhost/test?sslmode=verify-full").url.query["sslmode"]
        == "verify-full"
    )


def test_reuse_account_not_session_and_reject_expired(client, db, sign_in, provider):
    first_id, first = sign_in()
    again_id, again = sign_in()
    assert first_id == again_id and first != again
    assert provider.key_requests == 1
    with Session(db) as session, session.begin():
        account = session.scalars(select(Account)).one()
        assert account.subject_digest == digest("fictional-user")
        assert provider.refresh_token.encode() not in account.refresh_token
        token = first["Authorization"].split()[1]
        device = session.get(DeviceSession, digest(token))
        assert device.digest != token
        device.expires_at = int(time.time()) - 1
    assert (
        client.post("/v1/sync", json={"changes": []}, headers=first).status_code == 401
    )
    assert client.delete("/v1/session", headers=again).status_code == 204
    assert client.delete("/v1/session", headers=again).status_code == 401


def test_challenge_used_once(client, provider):
    nonce = client.get("/v1/auth/challenge").json()["nonce"]
    payload = {
        "nonce": nonce,
        "authorizationCode": "bob",
        "identityToken": provider.token("bob", nonce=nonce),
    }
    assert client.post("/v1/auth/apple", json=payload).status_code == 200
    assert client.post("/v1/auth/apple", json=payload).status_code == 401


@pytest.mark.parametrize(
    "invalid",
    [
        "expired",
        "audience",
        "issuer",
        "nonce",
        "expired-nonce",
        "signature",
        "bad-format",
        "different-subject",
        "bad-code",
    ],
)
def test_invalid_credentials(client, db, provider, invalid):
    nonce = client.get("/v1/auth/challenge").json()["nonce"]
    overrides = {"nonce": nonce}
    if invalid == "expired":
        overrides["exp"] = int(time.time()) - 1
    if invalid == "audience":
        overrides["aud"] = "wrong"
    if invalid == "issuer":
        overrides["iss"] = "wrong"
    if invalid == "nonce":
        overrides["nonce"] = "wrong"
    if invalid == "expired-nonce":
        with Session(db) as session, session.begin():
            session.execute(update(Challenge).values(expires_at=0))
    if invalid == "different-subject":
        provider.exchanged_subject = "charlie"
    if invalid == "bad-code":
        provider.code_error = "invalid_grant"
    token = provider.token("bob", **overrides)
    if invalid == "signature":
        token = token.rsplit(".", 1)[0] + ".AAAA"
    if invalid == "bad-format":
        token = "not-a-token"
    response = client.post(
        "/v1/auth/apple",
        json={
            "nonce": nonce,
            "authorizationCode": "bob",
            "identityToken": token,
        },
    )
    assert response.status_code == 401
    assert token not in response.text
    with Session(db) as session:
        assert session.scalar(select(func.count()).select_from(Account)) == 0


def test_sensitive_request_not_echoed_or_logged(client, caplog):
    response = client.post("/v1/auth/apple", json={"identityToken": "fictional-input"})
    assert response.status_code == 422
    assert "fictional-input" not in response.text + caplog.text


def test_delete_requires_fresh_login_revoke_retry_and_cascade(
    client, db, provider, sign_in
):
    first_id, old = sign_in()
    with Session(db) as session, session.begin():
        session.execute(
            update(DeviceSession).values(
                issued_at=int(time.time()) - DELETION_FRESHNESS
            )
        )
    assert client.delete("/v1/account", headers=old).status_code == 403
    assert provider.revoked == []
    _, current = sign_in()
    # A deletion tombstone also needs to disappear when the account is deleted.
    payload = {
        "changes": [
            {
                "id": "579eef81-d7b0-418a-b998-ba9ae0abc9a3",
                "mutationID": "ef57375e-a964-4b08-a7cd-e8e24f953d23",
                "baseVersion": 0,
                "segments": None,
            }
        ]
    }
    assert client.post("/v1/sync", headers=current, json=payload).status_code == 200
    provider.revoke_status = 503
    assert client.delete("/v1/account", headers=current).status_code == 503
    assert client.post("/v1/sync", headers=old, json=payload).status_code == 200
    provider.revoke_status = 200
    assert client.delete("/v1/account", headers=current).status_code == 204
    assert provider.revoked == [provider.refresh_token, provider.refresh_token]
    with Session(db) as session:
        for model in (Record, Account, DeviceSession):
            assert session.scalar(select(func.count()).select_from(model)) == 0
    for credentials in (old, current):
        assert (
            client.post("/v1/sync", headers=credentials, json=payload).status_code
            == 401
        )
    recreated, _ = sign_in()
    assert recreated != first_id


def test_linked_history_cannot_register_after_deletion(client, provider, sign_in, db):
    bound, first = sign_in()

    def returning(subject):
        nonce = client.get("/v1/auth/challenge").json()["nonce"]
        return client.post(
            "/v1/auth/apple",
            json={
                "nonce": nonce,
                "authorizationCode": subject,
                "identityToken": provider.token(subject, nonce=nonce),
                "expectedAccountID": bound,
            },
        )

    assert returning("fictional-user").status_code == 200
    assert returning("different-user").status_code == 409
    assert client.delete("/v1/account", headers=first).status_code == 204
    assert returning("fictional-user").status_code == 409
    with Session(db) as session:
        assert session.scalar(select(func.count()).select_from(Account)) == 0
        assert session.scalar(select(func.count()).select_from(DeviceSession)) == 0
