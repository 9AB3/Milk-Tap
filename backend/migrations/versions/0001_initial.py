"""Initial account, challenge, session and encrypted feed schema."""

import sqlalchemy as sa
from alembic import op

revision = "0001"
down_revision = None


def upgrade() -> None:
    op.create_table(
        "accounts",
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("subject_digest", sa.String(64), unique=True, nullable=False),
        sa.Column("refresh_token", sa.LargeBinary(), nullable=False),
    )
    op.create_table(
        "challenges",
        sa.Column("digest", sa.String(64), primary_key=True),
        sa.Column("expires_at", sa.BigInteger(), index=True, nullable=False),
    )
    op.create_table(
        "device_sessions",
        sa.Column("digest", sa.String(64), primary_key=True),
        sa.Column(
            "account_id",
            sa.Uuid(),
            sa.ForeignKey("accounts.id", ondelete="CASCADE"),
            index=True,
            nullable=False,
        ),
        sa.Column("issued_at", sa.BigInteger(), nullable=False),
        sa.Column("expires_at", sa.BigInteger(), index=True, nullable=False),
    )
    op.create_table(
        "records",
        sa.Column(
            "account_id",
            sa.Uuid(),
            sa.ForeignKey("accounts.id", ondelete="CASCADE"),
            primary_key=True,
        ),
        sa.Column("id", sa.Uuid(), primary_key=True),
        sa.Column("mutation_id", sa.Uuid(), nullable=False),
        sa.Column("version", sa.BigInteger(), nullable=False),
        sa.Column("segments", sa.LargeBinary(), nullable=True),
    )


def downgrade() -> None:
    op.drop_table("records")
    op.drop_table("device_sessions")
    op.drop_table("challenges")
    op.drop_table("accounts")
