"""Run with python -m app.migrate from backend/. No Apple credentials needed."""

import os
from pathlib import Path

from alembic import command
from alembic.config import Config
from sqlalchemy import text
from sqlalchemy.engine import Engine

from .database import connect


def upgrade(engine: Engine) -> None:
    config = Config()
    config.set_main_option(
        "script_location", str(Path(__file__).resolve().parents[1] / "migrations")
    )
    with engine.begin() as connection:
        if engine.dialect.name == "postgresql":
            # Serialize upgrades when concurrent instances migrate during startup.
            connection.execute(text("SELECT pg_advisory_xact_lock(704421831)"))
        config.attributes["connection"] = connection
        command.upgrade(config, "head")


if __name__ == "__main__":
    upgrade(connect(os.environ["DATABASE_URL"]))
