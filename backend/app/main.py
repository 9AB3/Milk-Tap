"""Production entry point. Missing database or signing settings fail startup."""

import os

import httpx2 as httpx

from .api import create_app
from .apple import Apple
from .database import connect
from .vault import Vault

app = create_app(
    connect(os.environ["DATABASE_URL"]),
    Apple.from_environment(httpx.Client(timeout=8, follow_redirects=False)),
    Vault(os.environ["TOKEN_ENCRYPTION_KEY"]),
)
