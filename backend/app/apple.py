"""Sign in with Apple. The native app sends the literal server-issued nonce."""

import os
import secrets
import time
from threading import Lock

import httpx2 as httpx
import jwt
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

from .schemas import AppleLogin

ISSUER = "https://appleid.apple.com"


class InvalidLogin(Exception):
    pass


class AppleUnavailable(Exception):
    pass


class Apple:
    def __init__(
        self, client_id: str, team_id: str, key_id: str, pem: str, http: httpx.Client
    ):
        if not all((client_id.strip(), team_id.strip(), key_id.strip())):
            raise ValueError("Missing Apple configuration")
        key = serialization.load_pem_private_key(
            pem.replace("\\n", "\n").encode(), password=None
        )
        if not isinstance(key, ec.EllipticCurvePrivateKey) or not isinstance(
            key.curve, ec.SECP256R1
        ):
            raise ValueError("Apple requires an ES256 signing key")
        self.private_key = key
        self.client_id = client_id
        self.team_id = team_id
        self.key_id = key_id
        self.http = http
        self._keys = {}
        self._fetched_at = 0.0
        self._lock = Lock()

    @classmethod
    def from_environment(cls, http: httpx.Client):
        return cls(
            os.environ["APPLE_CLIENT_ID"],
            os.environ["APPLE_TEAM_ID"],
            os.environ["APPLE_KEY_ID"],
            os.environ["APPLE_PRIVATE_KEY"],
            http,
        )

    def _key(self, kid: str):
        # Only fetch from Apple's endpoint. Never follow a URL in a token header.
        with self._lock:
            age = time.monotonic() - self._fetched_at
            if not self._keys or age >= 3600 or (kid not in self._keys and age >= 30):
                try:
                    response = self.http.get(f"{ISSUER}/auth/keys")
                    response.raise_for_status()
                    keys = {
                        key["kid"]: jwt.PyJWK(key, algorithm="RS256").key
                        for key in response.json()["keys"]
                        if key.get("kty") == "RSA"
                        and key.get("alg") == "RS256"
                        and key.get("use") == "sig"
                    }
                    if not keys:
                        raise AppleUnavailable()
                    self._keys = keys
                    self._fetched_at = time.monotonic()
                except (
                    httpx.HTTPError,
                    KeyError,
                    ValueError,
                    TypeError,
                    jwt.PyJWTError,
                ) as exc:
                    raise AppleUnavailable() from exc
            if kid not in self._keys:
                raise InvalidLogin()
            return self._keys[kid]

    def _verify(self, token: str) -> dict:
        try:
            header = jwt.get_unverified_header(token)
            kid = header.get("kid")
            if header.get("alg") != "RS256" or not isinstance(kid, str) or not kid:
                raise InvalidLogin()
            claims = jwt.decode(
                token,
                self._key(kid),
                algorithms=["RS256"],
                audience=self.client_id,
                issuer=ISSUER,
                options={
                    "require": ["iss", "aud", "iat", "exp", "sub"],
                    "strict_aud": True,
                },
            )
            if not claims["sub"]:
                raise InvalidLogin()
            return claims
        except (jwt.PyJWTError, TypeError, ValueError, OverflowError) as exc:
            raise InvalidLogin() from exc

    def _client_secret(self) -> str:
        now = int(time.time())
        return jwt.encode(
            dict(
                iss=self.team_id, iat=now, exp=now + 300, aud=ISSUER, sub=self.client_id
            ),
            self.private_key,
            algorithm="ES256",
            headers={"kid": self.key_id},
        )

    def _post(self, path: str, **data: str) -> httpx.Response:
        try:
            response = self.http.post(
                f"{ISSUER}/auth/{path}",
                data={
                    "client_id": self.client_id,
                    "client_secret": self._client_secret(),
                    **data,
                },
            )
            if (
                path == "token"
                and response.status_code == 400
                and response.json().get("error") == "invalid_grant"
            ):
                raise InvalidLogin()
            response.raise_for_status()
            return response
        except (httpx.HTTPError, ValueError) as exc:
            raise AppleUnavailable() from exc

    def authenticate(self, login: AppleLogin) -> tuple[str, str]:
        claims = self._verify(login.identityToken)
        nonce = claims.get("nonce")
        if not isinstance(nonce, str) or not secrets.compare_digest(
            nonce.encode(), login.nonce.encode()
        ):
            raise InvalidLogin()
        response = self._post(
            "token", code=login.authorizationCode, grant_type="authorization_code"
        )
        try:
            body = response.json()
            refresh = body["refresh_token"]
            exchanged = self._verify(body["id_token"])
        except (ValueError, KeyError, TypeError) as exc:
            raise AppleUnavailable() from exc
        if exchanged["sub"] != claims["sub"] or exchanged.get("nonce", nonce) != nonce:
            raise InvalidLogin()
        if not isinstance(refresh, str) or not refresh:
            raise AppleUnavailable()
        return claims["sub"], refresh

    def revoke(self, refresh_token: str):
        self._post("revoke", token=refresh_token, token_type_hint="refresh_token")
