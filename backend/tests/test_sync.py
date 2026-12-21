from concurrent.futures import ThreadPoolExecutor
from uuid import uuid4

import pytest
from sqlalchemy import select
from sqlalchemy.orm import Session

from app.database import Record

# 02:10, 02:18 and 02:25 UTC on the same fictional day.
START = 1_735_697_400_000
SEGMENTS = [
    {"side": "left", "start": START, "end": START + 480_000},
    {"side": "right", "start": START + 480_000, "end": START + 900_000},
]


def change(feed=None, base=0, segments=SEGMENTS):
    return {
        "id": feed or str(uuid4()),
        "mutationID": str(uuid4()),
        "baseVersion": base,
        "segments": segments,
    }


def send(client, auth, *changes):
    response = client.post("/v1/sync", headers=auth, json={"changes": list(changes)})
    assert response.status_code == 200, response.text
    return response.json()["records"]


def test_offline_retry_restore_edit_delete_and_undo(client, sign_in, db):
    _, phone = sign_in()
    _, tablet = sign_in()
    item = change()
    feed = item["id"]
    saved = send(client, phone, item)
    assert saved == [
        {
            "id": feed,
            "mutationID": item["mutationID"],
            "version": 1,
            "segments": SEGMENTS,
        }
    ]
    assert send(client, phone, item) == saved
    assert send(client, tablet) == saved
    with Session(db) as session:
        encrypted = session.scalars(select(Record)).one().segments
        assert b"left" not in encrypted and str(START).encode() not in encrypted
    edit = change(feed, 1, SEGMENTS[:1])
    edited = send(client, tablet, edit)
    assert edited[0]["version"] == 2 and edited[0]["segments"] == SEGMENTS[:1]
    assert send(client, phone, item) == edited
    assert send(client, phone, change(feed, 1)) == edited
    removal = change(feed, 2, None)
    deleted = send(client, tablet, removal)
    assert deleted == [
        {
            "id": feed,
            "mutationID": removal["mutationID"],
            "version": 3,
            "segments": None,
        }
    ]
    assert send(client, phone, edit) == deleted
    assert send(client, phone, removal) == deleted
    assert send(client, phone) == deleted
    restored = send(client, tablet, change(feed, 3))
    assert restored[0]["version"] == 4 and restored[0]["segments"] == SEGMENTS


def test_same_ids_are_isolated_by_account(client, sign_in):
    _, first = sign_in("fictional-first")
    _, second = sign_in("fictional-second")
    item = change()
    saved = send(client, first, item)
    assert send(client, second) == []
    other = send(client, second, change(item["id"], 0, SEGMENTS[:1]))
    assert other[0]["version"] == 1 and other[0]["segments"] == SEGMENTS[:1]
    assert send(client, first) == saved
    assert client.delete("/v1/account", headers=second).status_code == 204
    assert send(client, first) == saved


def test_no_client_supplied_account(client, sign_in):
    _, auth = sign_in()
    stream = {"changes": [change()]}
    assert client.post("/v1/sync", json=stream).status_code == 401
    assert (
        client.post(
            "/v1/sync", headers={"Authorization": "Bearer invalid"}, json=stream
        ).status_code
        == 401
    )
    assert (
        client.post(
            "/v1/sync", headers=auth, json={**stream, "accountID": str(uuid4())}
        ).status_code
        == 422
    )
    assert send(client, auth) == []


@pytest.mark.parametrize(
    "bad",
    [
        [],
        [{"side": "left", "start": 0, "end": 0}],
        [{"side": "both", "start": 0, "end": 1}],
        [{"side": "left", "start": 0.1, "end": 1}],
        [{"side": "right", "start": False, "end": 1}],
        [{"side": "left", "start": -1, "end": 1}],
        [{"side": "left", "start": 0, "end": 253402300800000}],
        [SEGMENTS[0], {**SEGMENTS[1], "side": "left"}],
        [SEGMENTS[0], {**SEGMENTS[1], "start": START + 480_001}],
        [SEGMENTS[0], {**SEGMENTS[1], "start": START + 479_999}],
        [
            {"side": ("left" if n % 2 else "right"), "start": n, "end": n + 1}
            for n in range(257)
        ],
    ],
)
def test_reject_malformed_batch_atomically(client, sign_in, bad):
    _, auth = sign_in()
    response = client.post(
        "/v1/sync", headers=auth, json={"changes": [change(), change(segments=bad)]}
    )
    assert response.status_code == 422
    assert send(client, auth) == []


def test_limits_and_duplicate_ids(client, sign_in):
    _, auth = sign_in()
    item = change()
    for changes in ([item, item], [change() for _ in range(101)], [change(base=-1)]):
        result = client.post("/v1/sync", headers=auth, json={"changes": changes})
        assert result.status_code == 422
    assert send(client, auth) == []
    assert len(send(client, auth, *[change() for _ in range(100)])) == 100
    assert (
        client.post("/v1/sync", headers=auth, content=b"x" * 3_200_000).status_code
        == 413
    )


def test_concurrent_write_serialization(client, db, sign_in):
    if db.dialect.name != "postgresql":
        pytest.skip("Row-level locking requires PostgreSQL")
    _, auth = sign_in()
    _, other = sign_in()
    feed = str(uuid4())
    with ThreadPoolExecutor(max_workers=2) as pool:
        left = pool.submit(send, client, auth, change(feed))
        right = pool.submit(send, client, other, change(feed, 0, SEGMENTS[:1]))
    assert left.result() == right.result() == send(client, auth)
    assert left.result()[0]["version"] == 1


def test_omitted_segments_cannot_delete(client, sign_in):
    _, auth = sign_in()
    item = change()
    saved = send(client, auth, item)
    incomplete_edit = change(item["id"], 1)
    del incomplete_edit["segments"]
    response = client.post(
        "/v1/sync", headers=auth, json={"changes": [incomplete_edit]}
    )
    assert response.status_code == 422
    assert send(client, auth) == saved
