"""First Hop save service: one progress record for each private sync code.

  python server.py new "Michael"     create a sync code (shown once)
  python server.py list              list the names
  python server.py remove "Michael"  delete a code and its progress

The database address comes from PGHOST, PGDATABASE, PGUSER and PGPASSWORD.
"""
import hashlib, json, secrets, sys
from contextlib import asynccontextmanager

import psycopg
from fastapi import Depends, FastAPI, Header, HTTPException, Request
from psycopg.types.json import Jsonb
from psycopg_pool import ConnectionPool
from starlette.concurrency import run_in_threadpool

MAX = 200_000  # bytes for one learner
pool = ConnectionPool("", min_size=1, max_size=5, open=False)


def setup(c):
    c.execute("SELECT pg_advisory_xact_lock(7001)")  # several copies can start together
    c.execute("""CREATE TABLE IF NOT EXISTS learner(
        code_hash text PRIMARY KEY, name text UNIQUE NOT NULL,
        data jsonb, updated_at timestamptz)""")


def key(code):  # only a hash is stored, never the code itself
    return hashlib.sha256(code.strip().upper().encode()).hexdigest()


@asynccontextmanager
async def life(_):
    pool.open(wait=True, timeout=30)
    with pool.connection() as c:
        setup(c)
    yield
    pool.close()


app = FastAPI(lifespan=life, docs_url=None, redoc_url=None, openapi_url=None)


def learner(authorization: str | None = Header(None)):
    k = key((authorization or "").removeprefix("Bearer "))
    with pool.connection() as c:
        row = c.execute("SELECT data FROM learner WHERE code_hash=%s", (k,)).fetchone()
    if not row:
        raise HTTPException(401, "Unknown sync code")
    return k, row[0]


@app.get("/health")
def health():
    with pool.connection() as c:
        c.execute("SELECT 1")
    return {"ok": True}


@app.get("/progress")
def read(who=Depends(learner)):
    return who[1]


def store(k, d):
    with pool.connection() as c:
        c.execute("UPDATE learner SET data=%s, updated_at=now() WHERE code_hash=%s", (Jsonb(d), k))


@app.put("/progress")
async def write(request: Request, who=Depends(learner)):
    body = b""
    async for part in request.stream():
        body += part
        if len(body) > MAX:
            raise HTTPException(413, "Too large")
    try:
        d = json.loads(body)
    except ValueError:
        raise HTTPException(400, "Not JSON")
    if not isinstance(d, dict) or d.get("v") != 1 or b"\\u0000" in body:
        raise HTTPException(400, "Not a First Hop record")
    await run_in_threadpool(store, who[0], d)
    return {"ok": True}


if __name__ == "__main__":
    cmd, name = (sys.argv + ["", ""])[1:3]
    with psycopg.connect("") as c:
        setup(c)
        if cmd == "new" and name:
            raw = "".join(secrets.choice("ABCDEFGHJKMNPQRSTVWXYZ23456789") for _ in range(20))
            code = "-".join(raw[i:i + 5] for i in range(0, 20, 5))
            n = c.execute("INSERT INTO learner(code_hash,name) VALUES(%s,%s) ON CONFLICT DO NOTHING",
                          (key(code), name)).rowcount
            print(f"Sync code (write it down, it is shown once): {code}" if n
                  else "That name already has a code. Remove it first.")
        elif cmd == "list":
            for r in c.execute("SELECT name, updated_at FROM learner ORDER BY name"):
                print(r[0], "| last saved:", r[1] or "never")
        elif cmd == "remove" and name:
            print("Removed:", c.execute("DELETE FROM learner WHERE name=%s", (name,)).rowcount)
        else:
            print(__doc__)
