"""Use a fresh SQLite file or isolated temporary PostgreSQL schema per test."""

import json
import os
import time
from urllib.parse import parse_qs
from uuid import uuid4

import httpx2 as httpx
import jwt
import pytest
from cryptography.fernet import Fernet
from cryptography.hazmat.primitives import serialization as ser
from cryptography.hazmat.primitives.asymmetric import ec, rsa
from fastapi.testclient import TestClient
from sqlalchemy import text
from sqlalchemy.engine import make_url

from app.api import create_app
from app.apple import ISSUER, Apple
from app.database import connect
from app.migrate import upgrade
from app.vault import Vault

BUNDLE = "test.example.MilkTap"


@pytest.fixture
def db(tmp_path):
    url = os.getenv("TEST_DATABASE_URL")
    if not url:
        engine = connect(f"sqlite:///{tmp_path / 'data.db'}", testing=True)
        upgrade(engine)
        yield engine
        engine.dispose()
        return
    admin = connect(url, testing=True)
    schema = f"milk_tap_test_{uuid4().hex}"
    with admin.begin() as conn:
        conn.execute(text(f"CREATE SCHEMA {schema}"))
    test_url = make_url(url).update_query_dict({"options": f"-csearch_path={schema}"})
    engine = connect(test_url.render_as_string(hide_password=False), testing=True)
    try:
        upgrade(engine)
        yield engine
    finally:
        engine.dispose()
        with admin.begin() as conn:
            conn.execute(text(f"DROP SCHEMA {schema} CASCADE"))
        admin.dispose()


@pytest.fixture(scope="session")
def keys():
    return rsa.generate_private_key(
        public_exponent=65537, key_size=2048
    ), ec.generate_private_key(ec.SECP256R1())


class SimulatedApple:
    def __init__(self, keys):
        self.rsa, self.ec = keys
        self.refresh_token = uuid4().hex
        self.revoke_status = 200
        self.revoked = []
        self.code_error = None
        self.exchanged_subject = None
        self.key_requests = 0

    def token(self, subject, **overrides):
        now = int(time.time())
        claims = {
            "iss": ISSUER,
            "aud": BUNDLE,
            "iat": now,
            "exp": now + 300,
            "sub": subject,
            **overrides,
        }
        return jwt.encode(claims, self.rsa, algorithm="RS256", headers={"kid": "test"})

    def handle(self, request):
        assert request.url.host == "appleid.apple.com"
        if request.url.path == "/auth/keys":
            self.key_requests += 1
            public = json.loads(
                jwt.algorithms.RSAAlgorithm.to_jwk(self.rsa.public_key())
            )
            return httpx.Response(
                200,
                json={
                    "keys": [{**public, "kid": "test", "alg": "RS256", "use": "sig"}]
                },
            )
        data = parse_qs(request.content.decode())
        assert data["client_id"] == [BUNDLE]
        secret = data["client_secret"][0]
        assert jwt.get_unverified_header(secret)["kid"] == "key-id"
        claims = jwt.decode(
            secret,
            self.ec.public_key(),
            algorithms=["ES256"],
            issuer="team-id",
            audience=ISSUER,
        )
        assert claims["sub"] == BUNDLE
        if request.url.path == "/auth/token":
            assert data["grant_type"] == ["authorization_code"]
            if self.code_error:
                return httpx.Response(400, json={"error": self.code_error})
            return httpx.Response(
                200,
                json={
                    "id_token": self.token(self.exchanged_subject or data["code"][0]),
                    "refresh_token": self.refresh_token,
                },
            )
        assert request.url.path == "/auth/revoke"
        assert data["token_type_hint"] == ["refresh_token"]
        self.revoked.append(data["token"][0])
        return httpx.Response(self.revoke_status)


@pytest.fixture
def provider(keys):
    return SimulatedApple(keys)


@pytest.fixture
def vault():
    return Vault(Fernet.generate_key())


@pytest.fixture
def client(db, vault, provider):
    pem = (
        provider.ec.private_bytes(
            ser.Encoding.PEM, ser.PrivateFormat.PKCS8, ser.NoEncryption()
        )
        .decode()
        .replace("\n", "\\n")
    )
    apple = Apple(
        BUNDLE,
        "team-id",
        "key-id",
        pem,
        httpx.Client(transport=httpx.MockTransport(provider.handle)),
    )
    with TestClient(create_app(db, apple, vault)) as test_client:
        yield test_client


@pytest.fixture
def sign_in(client, provider):
    def issue(subject="fictional-user"):
        nonce = client.get("/v1/auth/challenge").json()["nonce"]
        response = client.post(
            "/v1/auth/apple",
            json={
                "nonce": nonce,
                "authorizationCode": subject,
                "identityToken": provider.token(subject, nonce=nonce),
            },
        )
        assert response.status_code == 200
        data = response.json()
        return data["accountID"], {"Authorization": "Bearer " + data["token"]}

    return issue
