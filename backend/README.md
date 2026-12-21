# Milk Tap backup API

This FastAPI service registers users through Sign in with Apple and backs up completed feeds in PostgreSQL. The active timer and reminder settings stay on each iPhone. All commands below assume the working directory is `backend/`.

## Test locally

Use Python 3.12. Tests generate short-lived keys, simulate Apple's HTTP responses and use fictional records. No Apple account or service credentials are needed.

```sh
python3.12 -m venv .venv
. .venv/bin/activate
python -m pip install -r requirements-dev.txt
ruff check app migrations tests
ruff format --check app migrations tests
python -m pytest -q
```

The default suite runs the real migrations against temporary SQLite files. It skips one PostgreSQL concurrency test. A separate Linux integration test requires Swift 6 on PATH and the full repository. It compiles the production Swift transport and store, sends their exact sync bodies to FastAPI and verifies two-device recovery and deletion. It skips automatically on other platforms or when Swift is unavailable. For the full suite, point `TEST_DATABASE_URL` at a **disposable PostgreSQL database** and rerun pytest. The test role needs permission to create schemas. Each test uses a unique schema, then drops only that schema. Production uses `DATABASE_URL` and enforces PostgreSQL over TLS.

To update dependencies, review changes to the two `.in` files and regenerate both locks with the same Python version. Review the pinned diff and run both suites before deployment.

```sh
uv pip compile requirements.in --output-file requirements.txt --no-annotate --no-header --upgrade
uv pip compile requirements-dev.in --constraint requirements.txt --output-file requirements-dev.txt --no-annotate --no-header --upgrade
```

## Configure and deploy

Use a web service and PostgreSQL in the same region in **Spectatore → Milk Tap**. Confirm the plan, data retention and recovery guarantees before accepting costs or handling real data. Restrict database network access to the service. Keep secrets in Render's environment configuration and an access-controlled backup. Never place secrets in iOS, a Blueprint, a support ticket, a terminal recording or Git.

| Variable | Value |
| --- | --- |
| `DATABASE_URL` | PostgreSQL connection URL. TLS defaults to `sslmode=require`. Prefer `verify-full` with a matching hostname and trusted CA when supported. |
| `APPLE_CLIENT_ID` | Exact iPhone app bundle ID registered for Sign in with Apple. |
| `APPLE_TEAM_ID` | Apple Developer Team ID. |
| `APPLE_KEY_ID` | ID of the Sign in with Apple key associated with this app. |
| `APPLE_PRIVATE_KEY` | Full PEM from the Apple `.p8` file. Actual line breaks and escaped `\n` are accepted. |
| `TOKEN_ENCRYPTION_KEY` | A Fernet key generated once per environment. Retain it separately from database backups. |

In a trusted local terminal with the virtual environment activated, use `python -c 'from cryptography.fernet import Fernet; print(Fernet.generate_key().decode())'` once and transfer the output privately to secret storage. **Losing or replacing this key makes existing records and Apple revocation tokens unreadable.** Rotation requires a coordinated re-encryption migration with both keys and a verified recovery plan.

| Render setting | Value |
| --- | --- |
| Root directory | `backend` |
| Runtime | Python 3.12 |
| Build | `python -m pip install -r requirements.txt` |
| Pre-deploy | `python -m app.migrate` |
| Start | `uvicorn app.main:app --host 0.0.0.0 --port $PORT --no-access-log` |
| Health check | `/healthz` |

If the selected plan lacks a pre-deploy step, use `python -m app.migrate && uvicorn app.main:app --host 0.0.0.0 --port $PORT --no-access-log` as the start command. The migration command needs only `DATABASE_URL`. It obtains a transactional PostgreSQL advisory lock before upgrading to the Alembic head. The API requires all six variables. Use TLS for all clients. Set the app's `MILK_TAP_API_BASE_URL` to the final HTTPS origin without a path, query, credentials or redirects.

Before release, verify `GET /healthz` returns HTTP 200 and `{"status":"ok"}`. This checks database access. Apple credentials need a separate device test. Use a signed build on two iPhones to verify registration, return sign-in, restore, edits, offline retries, sign-out and account deletion. Test Apple authorization revocation separately. Confirm proxy logs and crash reporting exclude tokens, request bodies and query strings containing user data. Configure edge rate limiting and alerts for HTTP 429 and 5xx responses. The service bounds authentication requests to 240 per worker per minute and JSON bodies to 3 MiB.

Take an encrypted backup before schema changes. Test restoration in isolation using the corresponding encryption key. If a release fails, roll back to a compatible application revision. Avoid destructive schema downgrades. Review deletions that occurred after the backup before reopening any restored instance.

## API contract

JSON field names are case sensitive. Requests use fixed-length JSON bodies. A failed validation returns HTTP 422 without echoing submitted data. HTTP 401 requires a new Apple sign-in. HTTP 503 indicates a temporary service failure.

1. `GET /v1/auth/challenge` returns `{"nonce":"…"}`. Pass that value unchanged to the native Apple request. It expires after ten minutes and is consumed once, including on failed verification.
2. `POST /v1/auth/apple` accepts `identityToken`, `authorizationCode` and `nonce`. The server verifies Apple's RS256 signature, issuer, audience, issue time, expiry, subject and nonce, then exchanges the one-time code and verifies the returned identity. A device with linked history supplies its `expectedAccountID`, preventing accidental registration if the original account was deleted or a different Apple Account was chosen. HTTP 409 signals a mismatch. It returns `accountID` and an opaque 90-day `token`. Use `Authorization: Bearer <token>` on the remaining routes.
3. `POST /v1/sync` accepts at most 100 unique feed IDs in `changes`. Send an empty array to pull. A feed has 1–256 alternating, contiguous segments with positive duration. Dates are integer Unix milliseconds from 1970 through 9999. The following fictional example records eight minutes on the left and seven on the right.

```json
{
  "changes": [
    {
      "id": "3a0ed768-7ef7-4f40-8c3a-5077ed41d327",
      "mutationID": "e09dea1e-9272-4a66-aacc-ef85eb4017ac",
      "baseVersion": 0,
      "segments": [
        {"side":"left", "start":1735697400000, "end":1735697880000},
        {"side":"right", "start":1735697880000, "end":1735698300000}
      ]
    }
  ]
}
```

Every successful sync returns `records` containing the account's full history. Each row uses `version` in place of `baseVersion`. First writes start at base zero. Use the returned version and a fresh mutation ID for each edit. Reuse the same mutation ID and base for a network retry. A stale write receives the canonical row so the app can report the conflict. Per-account row locking serializes writes on PostgreSQL.

A deletion requires explicit `"segments": null` and the latest base version. The server retains the ID, mutation ID and version with an empty payload to prevent an offline device restoring a deleted feed. A later intentional undo can write new segments at the deletion version. The full snapshot is intended for one user's history. Measure response sizes and latency before increasing scope.

- `DELETE /v1/session` returns HTTP 204 and invalidates this device session.
- `DELETE /v1/account` requires a session issued less than 15 minutes ago. HTTP 403 requires fresh sign-in. The server asks Apple to revoke the refresh token before deleting the account, its feeds and all device sessions in one database transaction. Apple service errors leave the account available for retry. Success returns HTTP 204. Other devices may retain local copies, and database backups follow the operator's retention policy.

## Data protection

The service stores digests of the Apple subject, challenges and bearer tokens. Feed payloads and the latest Apple refresh token use authenticated encryption with owner-specific context. Server access to the key allows decryption during sync and account deletion. Record identifiers, versions, database metadata and ciphertext timestamps remain visible to database operators. Names and email addresses are unnecessary. Review the privacy policy, database retention schedule and incident procedures with the operator before production use.
