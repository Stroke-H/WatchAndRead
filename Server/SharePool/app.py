from collections import defaultdict, deque
from datetime import timezone
import hashlib
import secrets
import threading
import time
from uuid import UUID, uuid4
from typing import Annotated

from fastapi import FastAPI, Depends, Header, HTTPException, Query, Request
from fastapi.responses import JSONResponse
from pydantic import BaseModel, ConfigDict, Field, StringConstraints
import pymysql
from database import transaction

app = FastAPI(title="WatchAndRead Share Pool", docs_url=None, redoc_url=None)
Name = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=30)]
Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=2000)]


class ShareInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: UUID
    userName: Name
    novel: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=255)]
    idea: Annotated[str, StringConstraints(strip_whitespace=True, min_length=1, max_length=5000)]
    quoteText: str = Field(max_length=20000)
    chapterTitle: str = Field(default="", max_length=255)
    author: str = Field(default="", max_length=100)
    themeName: str = Field(default="水墨青绿", max_length=30)


class CommentInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    id: UUID
    userName: Name
    content: Text
    parentID: int | None = Field(default=None, gt=0)


# This bounded process-local bootstrap limit complements the deployment proxy's shared limit.
bootstrap = defaultdict(deque)
bootstrap_lock = threading.Lock()


@app.middleware("http")
async def bounded_body(request: Request, call_next):
    if request.method in ("POST", "PUT") and len(await request.body()) > 65536:
        return JSONResponse(status_code=413, content={"detail": "内容过长"})
    return await call_next(request)


@app.exception_handler(pymysql.MySQLError)
async def database_error(request, error):
    # Never expose SQL, server addresses or credentials to the client.
    return JSONResponse(status_code=503, content={"detail": "分享服务暂时不可用，请稍后重试"})


def identity(authorization: Annotated[str | None, Header()] = None):
    try:
        scheme, value = (authorization or "").split(" ", 1)
        key, secret = value.split(".", 1)
        key = str(UUID(key))
        if scheme.lower() != "bearer" or len(secret) != 64:
            raise ValueError()
    except ValueError:
        raise HTTPException(401, "请重新连接分享服务")
    with transaction() as c:
        c.execute("SELECT token_hash FROM share_pool_clients WHERE id=%s", (key,))
        row = c.fetchone()
    if not row or not secrets.compare_digest(row["token_hash"], hashlib.sha256(secret.encode()).hexdigest()):
        raise HTTPException(401, "请重新连接分享服务")
    return key


Client = Annotated[str, Depends(identity)]


def iso(value):
    return value.replace(tzinfo=timezone.utc).isoformat().replace("+00:00", "Z")


def share_result(row):
    return {"id": row["public_id"], "remoteID": row["id"], "userName": row["userName"],
            "title": str(row["novel"]), "author": row["book_author"],
            "quoteText": row["quote_text"] or "", "chapterTitle": row["chapter_title"],
            "userReflection": row["idea"], "timestamp": iso(row["time"]),
            "themeName": row["theme_name"], "likesCount": row.get("likes_count", 0),
            "isLiked": bool(row.get("is_liked", 0))}


def idea_id(c, public_id):
    c.execute("SELECT id FROM idea WHERE public_id=%s", (str(public_id),))
    row = c.fetchone()
    if not row:
        raise HTTPException(404, "这张分享书页不存在")
    return row["id"]


def check_rate(c, client, table, column, limit):
    # table/column are server constants, never user input.
    c.execute(f"SELECT COUNT(*) AS n FROM {table} WHERE client_id=%s AND {column} > UTC_TIMESTAMP() - INTERVAL 1 MINUTE", (client,))
    if c.fetchone()["n"] >= limit:
        raise HTTPException(429, "发送太频繁，请稍后再试")


@app.get("/health")
def health():
    return {"status": "ok"}


@app.post("/v1/session")
def session(request: Request):
    ip = request.client.host if request.client else "unknown"
    now = time.monotonic()
    with bootstrap_lock:
        for key in list(bootstrap):
            if not bootstrap[key] or now - bootstrap[key][-1] > 3600:
                del bootstrap[key]
        if len(bootstrap) > 10000:
            raise HTTPException(429, "请稍后重试")
        recent = bootstrap[ip]
        while recent and now - recent[0] > 3600:
            recent.popleft()
        if len(recent) >= 20:
            raise HTTPException(429, "连接过于频繁，请稍后重试")
        recent.append(now)
    key, secret = str(uuid4()), secrets.token_hex(32)
    with transaction() as c:
        c.execute("INSERT INTO share_pool_clients (id, token_hash) VALUES (%s,%s)",
                  (key, hashlib.sha256(secret.encode()).hexdigest()))
    return {"token": key + "." + secret}


def select_shares(client):
    return ("SELECT i.*, (SELECT COUNT(*) FROM idea_likes l WHERE l.idea_id=i.id AND l.is_liked=1) AS likes_count, "
            "EXISTS(SELECT 1 FROM idea_likes l WHERE l.idea_id=i.id AND l.client_id=%s AND l.is_liked=1) AS is_liked "
            "FROM idea i ")


@app.get("/v1/shares")
def shares(client: Client, limit: int = Query(default=100, ge=1, le=100)):
    with transaction() as c:
        c.execute(select_shares(client) + "ORDER BY i.id DESC LIMIT %s", (client, limit))
        return {"items": [share_result(row) for row in c.fetchall()]}


@app.get("/v1/shares/ids")
def share_ids(client: Client, before: int | None = Query(default=None, gt=0),
              limit: int = Query(default=200, ge=1, le=500)):
    # Fetch only lightweight identifiers; the deck loads full text for its next two pages.
    with transaction() as c:
        if before is None:
            c.execute("SELECT id,public_id FROM idea ORDER BY id DESC LIMIT %s", (limit + 1,))
        else:
            c.execute("SELECT id,public_id FROM idea WHERE id<%s ORDER BY id DESC LIMIT %s", (before, limit + 1))
        rows = c.fetchall()
        more = len(rows) > limit
        rows = rows[:limit]
        return {"items": [row["public_id"] for row in rows],
                "nextBefore": rows[-1]["id"] if more else None}


@app.get("/v1/shares/{share}")
def share_page(share: UUID, client: Client):
    with transaction() as c:
        c.execute(select_shares(client) + "WHERE i.public_id=%s", (client, str(share)))
        row = c.fetchone()
        if not row:
            raise HTTPException(404, "这张分享书页不存在")
        return share_result(row)


class LikeInput(BaseModel):
    model_config = ConfigDict(extra="forbid")
    liked: bool = Field(strict=True)


@app.put("/v1/shares/{share}/like")
def set_like(share: UUID, body: LikeInput, client: Client):
    with transaction() as c:
        key = idea_id(c, share)
        c.execute("""INSERT INTO idea_likes (idea_id,client_id,is_liked)
                  VALUES (%s,%s,%s) ON DUPLICATE KEY UPDATE is_liked=VALUES(is_liked)""",
                  (key, client, int(body.liked)))
        c.execute("SELECT COUNT(*) AS n FROM idea_likes WHERE idea_id=%s AND is_liked=1", (key,))
        return {"likesCount": c.fetchone()["n"], "isLiked": body.liked}


@app.post("/v1/shares")
def publish(body: ShareInput, client: Client):
    with transaction() as c:
        # Lock the anonymous identity row to serialize rate checks and duplicate retries.
        c.execute("SELECT id FROM share_pool_clients WHERE id=%s FOR UPDATE", (client,))
        c.execute("SELECT * FROM idea WHERE public_id=%s", (str(body.id),))
        existing = c.fetchone()
        if existing:
            if existing["client_id"] != client:
                raise HTTPException(409, "分享标识冲突")
            return share_result(existing)
        check_rate(c, client, "idea", "time", 3)
        c.execute("""INSERT INTO idea (public_id,client_id,userName,novel,idea,time,
                  quote_text,chapter_title,book_author,theme_name)
                  VALUES (%s,%s,%s,%s,%s,UTC_TIMESTAMP(),%s,%s,%s,%s)""",
                  (str(body.id), client, body.userName, body.novel, body.idea,
                   body.quoteText, body.chapterTitle, body.author, body.themeName))
        c.execute("SELECT * FROM idea WHERE id=%s", (c.lastrowid,))
        return share_result(c.fetchone())


def comment_parents(cursor, rows):
    ids = list({row["parent_id"] for row in rows if row["parent_id"] is not None})
    if not ids:
        return {}
    cursor.execute("SELECT id,user_name,content,deleted_at FROM idea_comments WHERE id IN (" +
                   ",".join(["%s"] * len(ids)) + ")", ids)
    return {row["id"]: row for row in cursor.fetchall()}


def comment_result(row, client, parents=None):
    parent = (parents or {}).get(row["parent_id"])

    return {"id": row["id"], "requestID": row["public_id"], "parentID": row["parent_id"],
            "userName": row["user_name"], "content": row["content"] if row["deleted_at"] is None else "该评论已删除",
            "timestamp": iso(row["created_at"]), "isMine": row["client_id"] == client,
            "isDeleted": row["deleted_at"] is not None,
            "parentUserName": parent["user_name"] if parent else None,
            "parentContent": (parent["content"] if parent["deleted_at"] is None else "该评论已删除") if parent else None}


@app.get("/v1/shares/{share}/comments")
def comments(share: UUID, client: Client, before: int | None = Query(default=None, gt=0),
             limit: int = Query(default=30, ge=1, le=50)):
    with transaction() as c:
        key = idea_id(c, share)
        if before is None:
            c.execute("SELECT * FROM idea_comments WHERE idea_id=%s ORDER BY id DESC LIMIT %s", (key, limit + 1))
        else:
            c.execute("SELECT * FROM idea_comments WHERE idea_id=%s AND id<%s ORDER BY id DESC LIMIT %s", (key, before, limit + 1))
        rows = c.fetchall()
        more = len(rows) > limit
        rows = rows[:limit]
        parents = comment_parents(c, rows)
        return {"items": [comment_result(row, client, parents) for row in rows],
                "nextBefore": rows[-1]["id"] if more else None}


@app.post("/v1/shares/{share}/comments")
def post_comment(share: UUID, body: CommentInput, client: Client):
    with transaction() as c:
        c.execute("SELECT id FROM share_pool_clients WHERE id=%s FOR UPDATE", (client,))
        key = idea_id(c, share)
        c.execute("SELECT * FROM idea_comments WHERE public_id=%s", (str(body.id),))
        existing = c.fetchone()
        if existing:
            if existing["client_id"] != client or existing["idea_id"] != key:
                raise HTTPException(409, "评论标识冲突")
            return comment_result(existing, client, comment_parents(c, [existing]))
        if body.parentID is not None:
            c.execute("SELECT id FROM idea_comments WHERE id=%s AND idea_id=%s AND deleted_at IS NULL", (body.parentID, key))
            if not c.fetchone():
                raise HTTPException(400, "回复的评论已不存在")
        check_rate(c, client, "idea_comments", "created_at", 10)
        c.execute("""INSERT INTO idea_comments (public_id,idea_id,parent_id,client_id,user_name,content,created_at)
                  VALUES (%s,%s,%s,%s,%s,%s,UTC_TIMESTAMP())""",
                  (str(body.id), key, body.parentID, client, body.userName, body.content))
        c.execute("SELECT * FROM idea_comments WHERE id=%s", (c.lastrowid,))
        row = c.fetchone()
        return comment_result(row, client, comment_parents(c, [row]))


@app.delete("/v1/shares/{share}/comments/{comment}")
def delete_comment(share: UUID, comment: int, client: Client):
    with transaction() as c:
        key = idea_id(c, share)
        c.execute("SELECT client_id FROM idea_comments WHERE id=%s AND idea_id=%s FOR UPDATE", (comment, key))
        row = c.fetchone()
        if not row:
            raise HTTPException(404, "评论不存在")
        if row["client_id"] != client:
            raise HTTPException(403, "只能删除自己的评论")
        c.execute("UPDATE idea_comments SET deleted_at=COALESCE(deleted_at,UTC_TIMESTAMP()), content='' WHERE id=%s", (comment,))
    return {"deleted": True}
