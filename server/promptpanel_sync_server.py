#!/usr/bin/env python3
"""
PromptPanel Open-Source Cloud Sync Server (v2.0)
Multi-tenant isolated sync service on the Python standard library plus `cryptography`.

Features:
- Token-isolated namespaces: Each Bearer token maps via SHA-256 to an isolated
  SQLite WAL database file (`namespaces/<sha256_prefix>.db`). Raw tokens are
  never persisted to disk.
- Optional token allowlist (`PP_SYNC_ALLOWED_TOKENS`) with constant-time HMAC
  verification for private server deployments.
- Server-side Conflict-to-Version-History merge: Concurrent edits from macOS,
  Android, and iOS never overwrite each other silently—displaced text is
  automatically preserved as an immutable `EntryVersion` record.
- Automatic rolling backups per namespace (`backups/<namespace>/`).
"""

from __future__ import annotations

import base64
import datetime
import gzip
import hashlib
import hmac
import io
import json
import os
import re
import shutil
import signal
import sqlite3
import sys
import threading
import time
import traceback
import urllib.error
import urllib.request
import uuid
import zlib
from contextlib import contextmanager
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Iterator
from urllib.parse import parse_qs, urlparse

try:
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
except ImportError:  # pragma: no cover
    AESGCM = None  # type: ignore[assignment,misc]

SERVER_VERSION = "2.4.0"
SCHEMA_VERSION = 2
HKDF_SALT_V2 = b"PromptPanel-HKDF-Salt-v2"
HKDF_INFO_AEAD_V2 = b"promptpanel-v2-aes256gcm-key\x01"
WIRE_AAD_V2 = b"promptpanel-aead-v2"
DB_ENC_PREFIX = "enc:v2:"
_CAMEL_BOUNDARY_RE = re.compile(r"(?<!^)(?=[A-Z])")
_EPOCH_UTC = datetime.datetime(1970, 1, 1, tzinfo=datetime.timezone.utc)


def _parse_env_int(name: str, default: int, minimum: int, maximum: int | None = None) -> int:
    raw = os.environ.get(name, str(default)).strip()
    try:
        value = int(raw)
    except ValueError as exc:
        raise ValueError(f"Environment variable {name}={raw!r} must be an integer") from exc
    if value < minimum or (maximum is not None and value > maximum):
        bound_desc = f"between {minimum} and {maximum}" if maximum is not None else f">= {minimum}"
        raise ValueError(f"Environment variable {name}={value} must be {bound_desc}")
    return value


HOST = os.environ.get("PP_SYNC_HOST", "0.0.0.0").strip() or "0.0.0.0"
PORT = _parse_env_int("PP_SYNC_PORT", 18787, minimum=1, maximum=65535)
DATA_DIR = Path(os.environ.get("PP_SYNC_DATA_DIR", "/var/lib/promptpanel-sync"))
MAX_BODY_BYTES = _parse_env_int("PP_SYNC_MAX_BODY_BYTES", 16 * 1024 * 1024, minimum=65536)
MAX_BACKUPS_PER_NAMESPACE = _parse_env_int("PP_SYNC_MAX_BACKUPS", 10, minimum=1, maximum=500)
MAX_GUARD_BACKUPS_PER_NAMESPACE = _parse_env_int("PP_SYNC_MAX_GUARD_BACKUPS", 5, minimum=1, maximum=100)
BACKUP_MIN_INTERVAL_SEC = _parse_env_int("PP_SYNC_BACKUP_MIN_INTERVAL_SEC", 600, minimum=0, maximum=86400)
GUARD_BACKUP_MIN_INTERVAL_SEC = 60
MASS_DELETE_MIN_COUNT = 3
MASS_DELETE_RATIO_THRESHOLD = 0.25
raw_allowed = os.environ.get("PP_SYNC_ALLOWED_TOKENS", "").strip()
ALLOWED_TOKENS = [t.strip() for t in raw_allowed.split(",") if t.strip()]
MAX_TENANTS = _parse_env_int("PP_SYNC_MAX_TENANTS", 64, minimum=1, maximum=100000)
AUTH_FAIL_WINDOW_SEC = _parse_env_int("PP_SYNC_AUTH_FAIL_WINDOW_SEC", 60, minimum=1, maximum=86400)
AUTH_FAIL_MAX = _parse_env_int("PP_SYNC_AUTH_FAIL_MAX", 20, minimum=1, maximum=10000)
CORS_ORIGIN = os.environ.get("PP_SYNC_CORS_ORIGIN", "").strip()
raw_trusted_proxies = os.environ.get("PP_SYNC_TRUSTED_PROXIES", "").strip()
TRUSTED_PROXIES: set[str] = {"127.0.0.1", "::1"} | {
    p.strip() for p in raw_trusted_proxies.split(",") if p.strip()
}
GITHUB_RELEASE_REPO = os.environ.get("PP_SYNC_GITHUB_REPO", "qilaidev/PromptPanel").strip() or "qilaidev/PromptPanel"
MAX_CONNECTIONS = _parse_env_int("PP_SYNC_MAX_CONNECTIONS", 128, minimum=4, maximum=4096)
MAX_CONCURRENT_SYNCS = _parse_env_int("PP_SYNC_MAX_CONCURRENT_SYNCS", 4, minimum=1, maximum=256)
SYNC_SLOT_WAIT_SEC = 10
ALLOW_PLAINTEXT = os.environ.get("PP_SYNC_ALLOW_PLAINTEXT", "").strip().lower() in ("1", "true", "yes")
UPDATE_RETRY_INTERVAL_SEC = 60
UPDATE_CACHE_TTL_SEC = _parse_env_int("PP_SYNC_UPDATE_CACHE_TTL_SEC", 300, minimum=10, maximum=86400)

# Fixed lock stripes: bounded memory, and a lock can never be evicted while a thread is about to take it.
_NAMESPACE_LOCKS = tuple(threading.Lock() for _ in range(256))
_SYNC_SLOTS = threading.BoundedSemaphore(MAX_CONCURRENT_SYNCS)
_GLOBAL_LOCK = threading.Lock()
_AUTH_RATE_LOCK = threading.Lock()
_AUTH_FAIL_HISTORY: dict[str, list[float]] = {}
_TENANT_CREATE_LOCK = threading.Lock()
_RELEASE_CACHE_LOCK = threading.Lock()
_MANIFEST_REFRESH_LOCK = threading.Lock()
_ASSET_DOWNLOAD_LOCKS: dict[str, threading.Lock] = {}
_VERIFIED_ASSET_HASHES: dict[str, tuple[int, int, str]] = {}
_AESGCM_CACHE: dict[bytes, Any] = {}
_TOKEN_DERIVED_CACHE: dict[bytes, tuple[str, bytes]] = {}
_INITIALIZED_DB_PATHS: set[str] = set()
_CACHED_RELEASE_MANIFEST: dict[str, Any] | None = None
_CACHED_RELEASE_FETCHED_MONO: float = 0.0
_LAST_RELEASE_ATTEMPT_MONO: float | None = None
_SERVER_START_MONOTONIC = time.monotonic()
_METRICS: dict[str, int] = {
    "requestsTotal": 0,
    "syncGetTotal": 0,
    "syncPostTotal": 0,
    "syncErrorsTotal": 0,
    "conflictsPreservedTotal": 0,
    "massDeletionsProtectedTotal": 0,
    "backupFailuresTotal": 0,
}


def log_event(message: str, level: str = "info", **fields: Any) -> None:
    record = {"timestamp": utc_now_iso(), "service": "promptpanel-sync-server", "level": level, **fields, "message": message}
    sys.stderr.write(json.dumps(record, ensure_ascii=False) + "\n")


def utc_now_iso() -> str:
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")


def parse_iso_epoch_ms(value: Any) -> int | None:
    """Parse an ISO8601 timestamp (Z, +00:00, with or without fractional seconds) into UTC epoch ms."""
    if not isinstance(value, str):
        return None
    raw = value.strip()
    if not raw:
        return None
    if raw.endswith(("Z", "z")):
        raw = raw[:-1] + "+00:00"
    try:
        parsed = datetime.datetime.fromisoformat(raw)
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=datetime.timezone.utc)
    else:
        parsed = parsed.astimezone(datetime.timezone.utc)
    delta = parsed - _EPOCH_UTC
    return (delta.days * 86400 + delta.seconds) * 1000 + (delta.microseconds // 1000)


def _is_iso_newer(a: Any, b: Any) -> bool:
    ms_a = parse_iso_epoch_ms(a)
    ms_b = parse_iso_epoch_ms(b)
    if ms_a is not None and ms_b is not None:
        return ms_a > ms_b
    if ms_a is not None:
        return True
    if ms_b is not None:
        return False
    return str(a or "") > str(b or "")


def _is_iso_older(a: Any, b: Any) -> bool:
    ms_a = parse_iso_epoch_ms(a)
    ms_b = parse_iso_epoch_ms(b)
    if ms_a is not None and ms_b is not None:
        return ms_a < ms_b
    if ms_a is None and ms_b is not None:
        return True
    if ms_a is not None and ms_b is None:
        return False
    return str(a or "") < str(b or "")


def _pick_newer_iso(a: Any, b: Any) -> str | None:
    a_str = str(a).strip() if isinstance(a, str) else ""
    b_str = str(b).strip() if isinstance(b, str) else ""
    if a_str and b_str:
        ms_a = parse_iso_epoch_ms(a_str)
        ms_b = parse_iso_epoch_ms(b_str)
        if ms_a is not None and ms_b is not None:
            return a_str if ms_a >= ms_b else b_str
        if ms_a is not None:
            return a_str
        if ms_b is not None:
            return b_str
        return a_str if a_str >= b_str else b_str
    return a_str or b_str or None


def _is_auth_rate_limited(client_ip: str) -> bool:
    now = time.monotonic()
    cutoff = now - AUTH_FAIL_WINDOW_SEC
    with _AUTH_RATE_LOCK:
        history = _AUTH_FAIL_HISTORY.get(client_ip)
        if not history:
            return False
        recent = [ts for ts in history if ts >= cutoff]
        if recent:
            _AUTH_FAIL_HISTORY[client_ip] = recent
        else:
            _AUTH_FAIL_HISTORY.pop(client_ip, None)
        return len(recent) >= AUTH_FAIL_MAX


def _record_auth_failure(client_ip: str) -> bool:
    """Record an auth failure for client_ip and return True if the burst limit is now exceeded."""
    now = time.monotonic()
    cutoff = now - AUTH_FAIL_WINDOW_SEC
    with _AUTH_RATE_LOCK:
        if len(_AUTH_FAIL_HISTORY) >= 4096:
            stale_ips = [
                ip for ip, timestamps in _AUTH_FAIL_HISTORY.items()
                if not timestamps or timestamps[-1] < cutoff
            ]
            for ip in stale_ips:
                _AUTH_FAIL_HISTORY.pop(ip, None)
            if len(_AUTH_FAIL_HISTORY) >= 4096:
                _AUTH_FAIL_HISTORY.clear()
        recent = [ts for ts in _AUTH_FAIL_HISTORY.get(client_ip, []) if ts >= cutoff]
        recent.append(now)
        _AUTH_FAIL_HISTORY[client_ip] = recent
        return len(recent) >= AUTH_FAIL_MAX


def namespace_db_path(namespace: str) -> Path:
    return DATA_DIR / "namespaces" / f"{namespace}.db"


def has_tenant_capacity() -> bool:
    """Return True if one more tenant database may be created under PP_SYNC_MAX_TENANTS."""
    if ALLOWED_TOKENS:
        return True
    return sum(1 for _ in (DATA_DIR / "namespaces").glob("*.db")) < MAX_TENANTS


def open_tenant_db(db_path: Path) -> sqlite3.Connection:
    """Open a tenant database, creating it if capacity allows. Check and creation are one atomic step."""
    if db_path.exists():
        return init_namespace_db(db_path)
    with _TENANT_CREATE_LOCK:
        if not db_path.exists() and not has_tenant_capacity():
            raise RequestError(HTTPStatus.FORBIDDEN, "Tenant capacity limit reached")
        return init_namespace_db(db_path)


@contextmanager
def sync_slot() -> Iterator[None]:
    """Bound how many full namespaces are decrypted in memory at the same time."""
    if not _SYNC_SLOTS.acquire(timeout=SYNC_SLOT_WAIT_SEC):
        raise RequestError(HTTPStatus.SERVICE_UNAVAILABLE, "Server is busy, please retry", retry_after=5)
    try:
        yield
    finally:
        _SYNC_SLOTS.release()


def _record_metric(key: str, delta: int = 1) -> None:
    if delta == 0:
        return
    with _GLOBAL_LOCK:
        _METRICS[key] = _METRICS.get(key, 0) + delta


def _snapshot_metrics() -> dict[str, int]:
    with _GLOBAL_LOCK:
        return dict(_METRICS)


def get_namespace_lock(namespace: str) -> threading.Lock:
    return _NAMESPACE_LOCKS[zlib.crc32(namespace.encode("utf-8")) % len(_NAMESPACE_LOCKS)]


def _get_aesgcm(aead_key: bytes) -> Any:
    cipher = _AESGCM_CACHE.get(aead_key)
    if cipher is None:
        with _GLOBAL_LOCK:
            cipher = _AESGCM_CACHE.get(aead_key)
            if cipher is None:
                if len(_AESGCM_CACHE) >= 256:
                    _AESGCM_CACHE.clear()
                cipher = AESGCM(aead_key)
                _AESGCM_CACHE[aead_key] = cipher
    return cipher


def derive_aead_key(token: str) -> bytes:
    """Derive a 256-bit AES-GCM key from the user's Bearer token via RFC 5869 HKDF-SHA256."""
    clean_token = token.strip().encode("utf-8")
    prk = hmac.new(HKDF_SALT_V2, clean_token, hashlib.sha256).digest()
    return hmac.new(prk, HKDF_INFO_AEAD_V2, hashlib.sha256).digest()


def verify_and_derive_namespace(auth_header: str | None) -> tuple[bool, str | None, bytes | None, str | None]:
    if not auth_header or not auth_header.lower().startswith("bearer "):
        return False, None, None, "Missing Authorization: Bearer <token> header"
    token = auth_header[7:].strip()
    if len(token) < 12:
        return False, None, None, "Bearer token must be at least 12 characters"

    token_bytes = token.encode("utf-8")
    if ALLOWED_TOKENS:
        matched = any(hmac.compare_digest(token_bytes, allowed.encode("utf-8")) for allowed in ALLOWED_TOKENS)
        if not matched:
            return False, None, None, "Invalid or unauthorized Bearer token"

    cache_key = hashlib.sha256(token_bytes).digest()
    with _GLOBAL_LOCK:
        cached = _TOKEN_DERIVED_CACHE.get(cache_key)
    if cached is not None:
        return True, cached[0], cached[1], None

    digest = hashlib.sha256(f"promptpanel-v2:{token}".encode("utf-8")).hexdigest()[:32]
    aead_key = derive_aead_key(token)
    with _GLOBAL_LOCK:
        if len(_TOKEN_DERIVED_CACHE) >= 256:
            _TOKEN_DERIVED_CACHE.clear()
        _TOKEN_DERIVED_CACHE[cache_key] = (digest, aead_key)
    return True, digest, aead_key, None


def encrypt_db_record(obj: dict[str, Any], aead_key: bytes | None, kind: str, record_id: str) -> str:
    raw_str = json.dumps(obj, ensure_ascii=False, separators=(",", ":"))
    if aead_key is None or AESGCM is None:
        return raw_str
    nonce = os.urandom(12)
    aad = f"kv:{kind}:{record_id}".encode("utf-8")
    ct_and_tag = _get_aesgcm(aead_key).encrypt(nonce, raw_str.encode("utf-8"), aad)
    return DB_ENC_PREFIX + base64.b64encode(nonce + ct_and_tag).decode("ascii")


def decrypt_db_record(raw_payload: str, aead_key: bytes | None, kind: str, record_id: str) -> tuple[dict[str, Any], bool]:
    """Return (parsed_dict, was_encrypted). Supports transparent migration from legacy plaintext rows."""
    if raw_payload.startswith(DB_ENC_PREFIX):
        if aead_key is None or AESGCM is None:
            raise ValueError("Cannot decrypt enc:v2 database record without AES-256-GCM key")
        combined = base64.b64decode(raw_payload[len(DB_ENC_PREFIX):])
        if len(combined) < 28:
            raise ValueError("Corrupted enc:v2 database record")
        nonce, ct_and_tag = combined[:12], combined[12:]
        aad = f"kv:{kind}:{record_id}".encode("utf-8")
        plain_bytes = _get_aesgcm(aead_key).decrypt(nonce, ct_and_tag, aad)
        return json.loads(plain_bytes.decode("utf-8")), True
    return json.loads(raw_payload), False


def encrypt_wire_envelope(envelope: dict[str, Any], aead_key: bytes) -> dict[str, Any]:
    """Compress with Gzip and encrypt with AES-256-GCM (12B nonce + ciphertext + 16B tag)."""
    if AESGCM is None:
        return envelope
    raw_json = json.dumps(envelope, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    compressed = gzip.compress(raw_json, compresslevel=6)
    nonce = os.urandom(12)
    ct_and_tag = _get_aesgcm(aead_key).encrypt(nonce, compressed, WIRE_AAD_V2)
    return {
        "cipher": "aes-256-gcm+gzip",
        "v": 2,
        "data": base64.b64encode(nonce + ct_and_tag).decode("ascii"),
    }


def decrypt_wire_envelope(incoming: dict[str, Any], aead_key: bytes | None) -> tuple[dict[str, Any], bool]:
    """Decrypt incoming wire envelope if encrypted with AES-256-GCM; returns (envelope_dict, was_encrypted)."""
    cipher_name = incoming.get("cipher")
    if not cipher_name:
        return incoming, False
    if cipher_name not in ("aes-256-gcm+gzip", "aes-256-gcm"):
        raise ValueError(f"Unsupported wire cipher: {cipher_name}")
    if aead_key is None or AESGCM is None:
        raise ValueError("AES-256-GCM key unavailable for wire decryption")
    b64_data = incoming.get("data")
    if not isinstance(b64_data, str) or not b64_data:
        raise ValueError("Encrypted envelope missing base64 'data' field")
    try:
        combined = base64.b64decode(b64_data)
    except Exception as exc:
        raise ValueError(f"Invalid base64 in encrypted envelope: {exc}") from exc
    if len(combined) < 28:
        raise ValueError("Encrypted envelope payload too short")
    nonce, ct_and_tag = combined[:12], combined[12:]
    try:
        decrypted = _get_aesgcm(aead_key).decrypt(nonce, ct_and_tag, WIRE_AAD_V2)
    except Exception as exc:
        raise ValueError("AES-256-GCM authentication tag verification failed") from exc

    if cipher_name == "aes-256-gcm+gzip" or decrypted[:2] == b"\x1f\x8b":
        try:
            with gzip.GzipFile(fileobj=io.BytesIO(decrypted)) as gz_file:
                decompressed = gz_file.read(MAX_BODY_BYTES + 1)
        except Exception as exc:
            raise ValueError(f"Invalid gzip stream inside encrypted envelope: {exc}") from exc
        if len(decompressed) > MAX_BODY_BYTES:
            raise ValueError(f"Decompressed encrypted payload exceeds max {MAX_BODY_BYTES} bytes")
        decrypted = decompressed

    try:
        parsed = json.loads(decrypted.decode("utf-8"))
    except Exception as exc:
        raise ValueError(f"Invalid JSON inside encrypted envelope: {exc}") from exc
    if not isinstance(parsed, dict):
        raise ValueError("Decrypted sync envelope root must be a JSON object")
    return parsed, True


def init_namespace_db(db_path: Path) -> sqlite3.Connection:
    db_path.parent.mkdir(parents=True, exist_ok=True)
    db_key = str(db_path.resolve())
    existed_on_disk = db_path.exists()
    conn = sqlite3.connect(str(db_path), timeout=15.0)
    conn.row_factory = sqlite3.Row
    conn.execute("PRAGMA busy_timeout=15000;")
    conn.execute("PRAGMA synchronous=NORMAL;")
    conn.execute("PRAGMA temp_store=MEMORY;")

    with _GLOBAL_LOCK:
        already_initialized = existed_on_disk and (db_key in _INITIALIZED_DB_PATHS)

    if not already_initialized:
        conn.execute("PRAGMA journal_mode=WAL;")
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS kv_records (
                kind TEXT NOT NULL,
                id TEXT NOT NULL,
                updated_at TEXT NOT NULL,
                payload_json TEXT NOT NULL,
                PRIMARY KEY (kind, id)
            );
            """
        )
        conn.execute(
            """
            CREATE INDEX IF NOT EXISTS idx_kv_kind_updated
            ON kv_records (kind, updated_at);
            """
        )
        conn.execute(
            """
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT NOT NULL
            );
            """
        )
        row = conn.execute("SELECT value FROM meta WHERE key = 'sync_revision'").fetchone()
        if row is None:
            has_records = conn.execute("SELECT 1 FROM kv_records LIMIT 1").fetchone() is not None
            init_rev = "1" if has_records else "0"
            with conn:
                conn.execute(
                    "INSERT OR IGNORE INTO meta (key, value) VALUES ('sync_revision', ?)",
                    (init_rev,),
                )
        with _GLOBAL_LOCK:
            _INITIALIZED_DB_PATHS.add(db_key)
    return conn


def get_sync_revision(conn: sqlite3.Connection) -> int:
    """Read the monotonic sync_revision; init_namespace_db guarantees the row. Never writes or commits."""
    row = conn.execute("SELECT value FROM meta WHERE key = 'sync_revision'").fetchone()
    try:
        return max(0, int(row["value"]))
    except (TypeError, ValueError) as exc:
        raise StorageError("Stored sync_revision is missing or invalid") from exc


def load_envelope_from_db(
    conn: sqlite3.Connection,
    device_id: str = "promptpanel-sync-server",
    aead_key: bytes | None = None,
) -> dict[str, Any]:
    """Read-only export. Legacy plaintext rows are encrypted by the next merge."""
    records: dict[str, list[dict[str, Any]]] = {"project": [], "entry": [], "version": []}
    for row in conn.execute("SELECT kind, id, payload_json FROM kv_records ORDER BY kind, updated_at"):
        kind = str(row["kind"])
        if kind in records:
            obj, _ = _open_stored_record(row["payload_json"], aead_key, kind, str(row["id"]))
            records[kind].append(obj)
    return build_envelope(get_sync_revision(conn), records["project"], records["entry"], records["version"], device_id)


def count_namespace_stats(db_path: Path) -> tuple[int, int, int]:
    if not db_path.exists():
        return 0, 0, 0
    conn = init_namespace_db(db_path)
    try:
        counts: dict[str, int] = {"project": 0, "entry": 0, "version": 0}
        for row in conn.execute("SELECT kind, COUNT(*) AS cnt FROM kv_records GROUP BY kind"):
            k = str(row["kind"])
            if k in counts:
                counts[k] = int(row["cnt"])
        return counts["project"], counts["entry"], counts["version"]
    finally:
        conn.close()


def rotate_namespace_backup(
    db_path: Path, namespace: str, is_guard: bool = False, min_interval: int | None = None
) -> None:
    if not db_path.exists():
        return
    backup_dir = DATA_DIR / "backups" / namespace
    backup_dir.mkdir(parents=True, exist_ok=True)
    prefix = "pre-drop" if is_guard else "sync"
    if min_interval is None:
        min_interval = GUARD_BACKUP_MIN_INTERVAL_SEC if is_guard else BACKUP_MIN_INTERVAL_SEC
    max_keep = MAX_GUARD_BACKUPS_PER_NAMESPACE if is_guard else MAX_BACKUPS_PER_NAMESPACE

    existing = sorted(backup_dir.glob(f"{prefix}-*.db"), key=lambda p: p.stat().st_mtime, reverse=True)
    if existing and min_interval > 0:
        try:
            if (time.time() - existing[0].stat().st_mtime) < min_interval:
                return
        except OSError:
            pass

    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d-%H%M%S-%f")
    target = backup_dir / f"{prefix}-{stamp}.db"
    if not target.exists():
        tmp_target = backup_dir / f".{prefix}-{stamp}-{uuid.uuid4().hex[:8]}.db.tmp"
        src_conn: sqlite3.Connection | None = None
        dst_conn: sqlite3.Connection | None = None
        try:
            src_conn = sqlite3.connect(str(db_path), timeout=15.0)
            dst_conn = sqlite3.connect(str(tmp_target), timeout=15.0)
            src_conn.backup(dst_conn)
            dst_conn.close()
            dst_conn = None
            src_conn.close()
            src_conn = None
            tmp_target.replace(target)
        except Exception:
            try:
                if tmp_target.exists():
                    tmp_target.unlink()
            except OSError:
                pass
            raise
        finally:
            if dst_conn is not None:
                dst_conn.close()
            if src_conn is not None:
                src_conn.close()
    backups = sorted(backup_dir.glob(f"{prefix}-*.db"), key=lambda p: p.stat().st_mtime, reverse=True)
    for stale in backups[max_keep:]:
        try:
            stale.unlink()
        except OSError:
            pass


def try_rotate_backup(db_path: Path, namespace: str, is_guard: bool = False) -> None:
    """Best-effort backup: a failure must not fail the sync, but it must be visible to the operator."""
    try:
        rotate_namespace_backup(db_path, namespace, is_guard=is_guard)
    except (OSError, sqlite3.Error) as exc:
        _record_metric("backupFailuresTotal")
        log_event(f"backup failed for {namespace[:12]}: {type(exc).__name__}: {exc}", level="error")


def check_storage_writable() -> bool:
    try:
        DATA_DIR.mkdir(parents=True, exist_ok=True)
        probe = DATA_DIR / f".health-probe-{os.getpid()}-{threading.get_ident()}"
        probe.write_bytes(b"ok")
        probe.unlink()
        return True
    except OSError:
        return False


_ASSET_VERSION_RE = re.compile(r"PromptPanel-([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)-")


def _compute_file_sha256(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while True:
            chunk = f.read(65536)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def _is_cached_asset_valid(target_path: Path, expected_sha: str) -> bool:
    try:
        st = target_path.stat()
    except OSError:
        return False
    if st.st_size <= 0:
        return False
    if not expected_sha:
        return True
    key = str(target_path)
    with _RELEASE_CACHE_LOCK:
        cached_meta = _VERIFIED_ASSET_HASHES.get(key)
    if cached_meta is not None and cached_meta[0] == st.st_mtime_ns and cached_meta[1] == st.st_size:
        return cached_meta[2] == expected_sha
    try:
        actual_sha = _compute_file_sha256(target_path).lower()
    except OSError:
        return False
    with _RELEASE_CACHE_LOCK:
        if len(_VERIFIED_ASSET_HASHES) >= 64:
            _VERIFIED_ASSET_HASHES.clear()
        _VERIFIED_ASSET_HASHES[key] = (st.st_mtime_ns, st.st_size, actual_sha)
    return actual_sha == expected_sha


def _get_asset_download_lock(name: str) -> threading.Lock:
    with _RELEASE_CACHE_LOCK:
        lock = _ASSET_DOWNLOAD_LOCKS.get(name)
        if lock is None:
            if len(_ASSET_DOWNLOAD_LOCKS) >= 64:
                unlocked = [k for k, v in _ASSET_DOWNLOAD_LOCKS.items() if not v.locked()]
                for k in unlocked:
                    _ASSET_DOWNLOAD_LOCKS.pop(k, None)
            lock = threading.Lock()
            _ASSET_DOWNLOAD_LOCKS[name] = lock
        return lock


def _parse_sha256sums_text(text: str) -> dict[str, str]:
    mapping: dict[str, str] = {}
    for line in (text or "").splitlines():
        parts = line.strip().split()
        if len(parts) >= 2 and len(parts[0]) == 64:
            fname = parts[-1].lstrip("*./")
            mapping[fname] = parts[0].lower()
    return mapping


def _fetch_url_bytes(url: str, timeout: float = 12.0, accept: str = "*/*") -> bytes:
    req = urllib.request.Request(
        url,
        headers={
            "User-Agent": f"PromptPanelSync/{SERVER_VERSION}",
            "Accept": accept,
        },
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read(2 * 1024 * 1024)


def _cached_release_manifest(force_refresh: bool) -> dict[str, Any] | None:
    """Return a usable cached manifest, or None when GitHub should be asked.

    Anonymous callers can request a refresh, so attempts (also failed ones) are spaced out: GitHub
    allows only 60 unauthenticated API calls per hour.
    """
    with _RELEASE_CACHE_LOCK:
        now = time.monotonic()
        recently_tried = (
            _LAST_RELEASE_ATTEMPT_MONO is not None and now - _LAST_RELEASE_ATTEMPT_MONO < UPDATE_RETRY_INTERVAL_SEC
        )
        if _CACHED_RELEASE_MANIFEST is None:
            if recently_tried:
                raise RuntimeError("Latest release manifest is unavailable, please retry later")
            return None
        fresh = now - _CACHED_RELEASE_FETCHED_MONO < UPDATE_CACHE_TTL_SEC
        return dict(_CACHED_RELEASE_MANIFEST) if recently_tried or (fresh and not force_refresh) else None


def _manifest_for_client(manifest: dict[str, Any], user_agent: str) -> dict[str, Any]:
    # Older updaters read only the top-level version. Never modify the shared cache.
    key = "macosZip" if user_agent.startswith("PromptPanel-macOS-Updater") else "androidApk"
    asset = manifest.get(key)
    if isinstance(asset, dict):
        match = _ASSET_VERSION_RE.match(str(asset.get("name") or ""))
        if match:
            return {**manifest, "version": match.group(1), "build": int(match.group(2))}
    return manifest


def resolve_latest_release_manifest(force_refresh: bool = False) -> dict[str, Any]:
    global _CACHED_RELEASE_MANIFEST, _CACHED_RELEASE_FETCHED_MONO, _LAST_RELEASE_ATTEMPT_MONO
    cached = _cached_release_manifest(force_refresh)
    if cached is not None:
        return cached

    with _MANIFEST_REFRESH_LOCK:
        cached = _cached_release_manifest(force_refresh)
        if cached is not None:
            return cached
        with _RELEASE_CACHE_LOCK:
            _LAST_RELEASE_ATTEMPT_MONO = time.monotonic()

        local_manifest_path = DATA_DIR / "releases" / "manifest.json"
        api_url = f"https://api.github.com/repos/{GITHUB_RELEASE_REPO}/releases/latest"
        try:
            raw_bytes = _fetch_url_bytes(api_url, timeout=10.0, accept="application/vnd.github+json")
            rel = json.loads(raw_bytes.decode("utf-8"))
            tag_name = str(rel.get("tag_name") or "").strip()
            sha_map: dict[str, str] = {}
            assets = rel.get("assets") or []

            for asset in assets:
                name = str(asset.get("name") or "")
                dl_url = str(asset.get("browser_download_url") or "")
                if name == "SHA256SUMS.txt" and dl_url:
                    try:
                        sums_text = _fetch_url_bytes(dl_url, timeout=10.0).decode("utf-8", errors="replace")
                        sha_map = _parse_sha256sums_text(sums_text)
                    except Exception:
                        pass

            macos_zip_info: dict[str, Any] | None = None
            macos_dmg_info: dict[str, Any] | None = None
            android_apk_info: dict[str, Any] | None = None

            for asset in assets:
                name = str(asset.get("name") or "")
                dl_url = str(asset.get("browser_download_url") or "")
                size_bytes = _safe_int(asset.get("size"), 0)
                if not name or not dl_url:
                    continue
                digest = str(asset.get("digest") or "")
                if digest.startswith("sha256:") and len(digest) == 71:
                    asset_sha = digest[7:].lower()
                else:
                    asset_sha = sha_map.get(name, "")

                if name.endswith("-macos.zip"):
                    macos_zip_info = {
                        "name": name,
                        "size": size_bytes,
                        "sha256": asset_sha,
                        "githubUrl": dl_url,
                        "mirrorPath": "/v1/update/download/macos.zip",
                    }
                elif name.endswith("-macos.dmg"):
                    macos_dmg_info = {
                        "name": name,
                        "size": size_bytes,
                        "sha256": asset_sha,
                        "githubUrl": dl_url,
                        "mirrorPath": "/v1/update/download/macos.dmg",
                    }
                elif name.endswith("-android.apk"):
                    android_apk_info = {
                        "name": name,
                        "size": size_bytes,
                        "sha256": asset_sha,
                        "githubUrl": dl_url,
                        "mirrorPath": "/v1/update/download/android.apk",
                    }

            default_asset = android_apk_info or macos_zip_info or macos_dmg_info or {}
            version = _ASSET_VERSION_RE.match(default_asset.get("name", ""))
            manifest = {
                "repository": GITHUB_RELEASE_REPO,
                "tag": tag_name,
                "version": version.group(1) if version else tag_name.lstrip("vV"),
                "build": int(version.group(2)) if version else 0,
                "publishedAt": str(rel.get("published_at") or ""),
                "releaseUrl": str(rel.get("html_url") or f"https://github.com/{GITHUB_RELEASE_REPO}/releases/latest"),
                "notes": str(rel.get("body") or "")[:4000],
                "macosZip": macos_zip_info,
                "macosDmg": macos_dmg_info,
                "androidApk": android_apk_info,
                "checkedAt": utc_now_iso(),
            }

            tmp_mf: Path | None = None
            try:
                rel_dir = DATA_DIR / "releases"
                rel_dir.mkdir(parents=True, exist_ok=True)
                tmp_mf = rel_dir / f".manifest.{uuid.uuid4().hex[:8]}.json.tmp"
                tmp_mf.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")
                tmp_mf.replace(local_manifest_path)
            except OSError:
                if tmp_mf is not None:
                    try:
                        if tmp_mf.exists():
                            tmp_mf.unlink()
                    except OSError:
                        pass

            with _RELEASE_CACHE_LOCK:
                _CACHED_RELEASE_MANIFEST = manifest
                _CACHED_RELEASE_FETCHED_MONO = time.monotonic()
            return dict(manifest)
        except Exception as exc:
            with _RELEASE_CACHE_LOCK:
                if _CACHED_RELEASE_MANIFEST is not None:
                    return dict(_CACHED_RELEASE_MANIFEST)
            if local_manifest_path.exists():
                try:
                    loaded = json.loads(local_manifest_path.read_text(encoding="utf-8"))
                    if isinstance(loaded, dict) and loaded.get("version"):
                        with _RELEASE_CACHE_LOCK:
                            _CACHED_RELEASE_MANIFEST = loaded
                            _CACHED_RELEASE_FETCHED_MONO = time.monotonic()
                        return dict(loaded)
                except Exception:
                    pass
            raise RuntimeError(f"Failed to query latest release manifest: {exc}") from exc


def ensure_cached_release_asset(asset_info: dict[str, Any]) -> Path:
    name = Path(str(asset_info.get("name") or "")).name
    github_url = str(asset_info.get("githubUrl") or "")
    expected_sha = str(asset_info.get("sha256") or "").lower().strip()
    if not name or not github_url:
        raise ValueError("Incomplete release asset metadata")

    rel_dir = DATA_DIR / "releases"
    rel_dir.mkdir(parents=True, exist_ok=True)
    target_path = rel_dir / name

    if _is_cached_asset_valid(target_path, expected_sha):
        return target_path

    asset_lock = _get_asset_download_lock(name)
    with asset_lock:
        if _is_cached_asset_valid(target_path, expected_sha):
            return target_path
        if target_path.exists():
            try:
                target_path.unlink()
            except OSError:
                pass

        tmp_path = rel_dir / f".{name}.{uuid.uuid4().hex[:8]}.tmp"
        req = urllib.request.Request(
            github_url,
            headers={"User-Agent": f"PromptPanelSync/{SERVER_VERSION}"},
        )
        hasher = hashlib.sha256()
        try:
            with urllib.request.urlopen(req, timeout=60.0) as resp, tmp_path.open("wb") as out_f:
                while True:
                    chunk = resp.read(65536)
                    if not chunk:
                        break
                    out_f.write(chunk)
                    hasher.update(chunk)
            actual_sha = hasher.hexdigest().lower()
            if expected_sha and actual_sha != expected_sha:
                raise ValueError(f"SHA-256 mismatch for {name}: expected {expected_sha}, got {actual_sha}")
            tmp_path.replace(target_path)
            try:
                st = target_path.stat()
                with _RELEASE_CACHE_LOCK:
                    _VERIFIED_ASSET_HASHES[str(target_path)] = (st.st_mtime_ns, st.st_size, actual_sha)
            except OSError:
                pass
        except Exception:
            try:
                if tmp_path.exists():
                    tmp_path.unlink()
            except OSError:
                pass
            raise

        # Prune older cached binaries of the same suffix to keep disk bounded
        suffix_key = "-android.apk" if name.endswith("-android.apk") else (
            "-macos.zip" if name.endswith("-macos.zip") else (
                "-macos.dmg" if name.endswith("-macos.dmg") else ""
            )
        )
        if suffix_key:
            for old_file in rel_dir.glob(f"*{suffix_key}"):
                if old_file.name != name:
                    try:
                        old_file.unlink()
                    except OSError:
                        pass

    return target_path


def _get_field(obj: dict[str, Any], camel_key: str, snake_key: str, default: Any = None) -> Any:
    val = obj.get(camel_key)
    if val is not None:
        return val
    val = obj.get(snake_key)
    if val is not None:
        return val
    return default


def _safe_int(val: Any, default: int = 0) -> int:
    try:
        if val is None or isinstance(val, bool):
            return default
        return int(val)
    except (TypeError, ValueError):
        return default


def _safe_bool(val: Any, default: bool = False) -> bool:
    if isinstance(val, bool):
        return val
    if isinstance(val, (int, float)):
        return bool(val)
    if isinstance(val, str):
        lowered = val.strip().lower()
        if lowered in ("true", "1", "yes"):
            return True
        if lowered in ("false", "0", "no", ""):
            return False
    return default


def _normalize_tags(raw_tags: Any) -> list[str]:
    if isinstance(raw_tags, list):
        return [str(t) for t in raw_tags if t is not None and str(t) != ""]
    if isinstance(raw_tags, str):
        return [t.strip() for t in re.split(r"[\s,，、]+", raw_tags) if t.strip()]
    return []


def _bump_iso_timestamp(reference_iso: str) -> str:
    now_ms = parse_iso_epoch_ms(utc_now_iso()) or 0
    ref_ms = parse_iso_epoch_ms(reference_iso)
    base_ms = max(now_ms, ref_ms) if ref_ms is not None else now_ms
    bumped_dt = datetime.datetime.fromtimestamp((base_ms + 2000) / 1000.0, tz=datetime.timezone.utc)
    return bumped_dt.isoformat(timespec="milliseconds").replace("+00:00", "Z")


def _prefer_camel_side(record: dict[str, Any]) -> bool:
    camel_u = str(record.get("updatedAt") or "")
    snake_u = str(record.get("updated_at") or "")
    if camel_u and snake_u:
        ms_c = parse_iso_epoch_ms(camel_u)
        ms_s = parse_iso_epoch_ms(snake_u)
        if ms_c is not None and ms_s is not None:
            return ms_c >= ms_s
        if ms_c is not None:
            return True
        if ms_s is not None:
            return False
        return camel_u >= snake_u
    return bool(camel_u)


def _pick_pair(
    record: dict[str, Any],
    camel_key: str,
    snake_key: str,
    prefer_camel: bool,
    default: Any = None,
    allow_none: bool = False,
) -> Any:
    first_key, second_key = (camel_key, snake_key) if prefer_camel else (snake_key, camel_key)
    if first_key in record:
        val = record.get(first_key)
        if allow_none or val is not None or second_key not in record:
            return val
    if second_key in record:
        return record.get(second_key)
    return default


def _normalize_project_payload(raw_proj: dict[str, Any]) -> dict[str, Any]:
    proj = dict(raw_proj)
    prefer_camel = _prefer_camel_side(proj)
    camel_u = str(proj.get("updatedAt") or "")
    snake_u = str(proj.get("updated_at") or "")
    resolved_updated = _pick_newer_iso(camel_u, snake_u) or utc_now_iso()
    resolved_created = str(_pick_pair(proj, "createdAt", "created_at", prefer_camel) or resolved_updated)
    is_def = _safe_bool(_pick_pair(proj, "isDefault", "is_default", prefer_camel, False), False)
    if prefer_camel:
        kind_raw = str(
            proj.get("groupKindRaw")
            or proj.get("groupKind")
            or proj.get("group_kind")
            or ("category" if is_def else "project")
        )
    else:
        kind_raw = str(
            proj.get("group_kind")
            or proj.get("groupKindRaw")
            or proj.get("groupKind")
            or ("category" if is_def else "project")
        )
    if kind_raw == "inbox":
        kind_raw = "builtin-inbox"
    is_arch = _safe_bool(_pick_pair(proj, "isArchived", "is_archived", prefer_camel, False), False)
    icon_raw = _pick_pair(proj, "iconName", "icon_name", prefer_camel, allow_none=True)
    icon_val = str(icon_raw) if icon_raw is not None else None
    deleted_raw = _pick_pair(proj, "deletedAt", "deleted_at", prefer_camel, allow_none=True)
    deleted_val = str(deleted_raw) if (deleted_raw is not None and str(deleted_raw).strip() != "") else None
    sort_val = _safe_int(_pick_pair(proj, "sortOrder", "sort_order", prefer_camel, 0), 0)

    proj["name"] = str(proj.get("name") or "")
    proj["isDefault"] = is_def
    proj["is_default"] = is_def
    proj["groupKindRaw"] = kind_raw
    proj["group_kind"] = kind_raw
    proj["isArchived"] = is_arch
    proj["is_archived"] = is_arch
    proj["iconName"] = icon_val
    proj["icon_name"] = icon_val
    proj["sortOrder"] = sort_val
    proj["sort_order"] = sort_val
    proj["createdAt"] = resolved_created
    proj["created_at"] = resolved_created
    proj["updatedAt"] = resolved_updated
    proj["updated_at"] = resolved_updated
    proj["deletedAt"] = deleted_val
    proj["deleted_at"] = deleted_val
    return proj


def _normalize_entry_payload(raw_entry: dict[str, Any]) -> dict[str, Any]:
    entry = dict(raw_entry)
    prefer_camel = _prefer_camel_side(entry)
    camel_u = str(entry.get("updatedAt") or "")
    snake_u = str(entry.get("updated_at") or "")
    resolved_updated = _pick_newer_iso(camel_u, snake_u) or utc_now_iso()
    resolved_created = str(_pick_pair(entry, "createdAt", "created_at", prefer_camel) or resolved_updated)
    proj_id = str(_pick_pair(entry, "projectId", "project_id", prefer_camel, "") or "")
    is_pin = _safe_bool(_pick_pair(entry, "isPinned", "is_pinned", prefer_camel, False), False)
    is_comp = _safe_bool(_pick_pair(entry, "isCompleted", "is_completed", prefer_camel, False), False)
    sort_val = _safe_int(_pick_pair(entry, "sortOrder", "sort_order", prefer_camel, 0), 0)
    use_c = max(
        _safe_int(entry.get("useCount"), 0),
        _safe_int(entry.get("use_count"), 0),
    )
    lu_c = entry.get("lastUsedAt")
    lu_s = entry.get("last_used_at")
    last_used = _pick_newer_iso(lu_c, lu_s)
    deleted_raw = _pick_pair(entry, "deletedAt", "deleted_at", prefer_camel, allow_none=True)
    deleted_val = str(deleted_raw) if (deleted_raw is not None and str(deleted_raw).strip() != "") else None
    src_raw = _pick_pair(entry, "sourceEntryId", "source_entry_id", prefer_camel, allow_none=True)
    src_val = str(src_raw) if (src_raw is not None and str(src_raw).strip() != "") else None

    entry["title"] = str(entry.get("title") or "")
    entry["content"] = str(entry.get("content") or "")
    entry["tags"] = _normalize_tags(entry.get("tags"))
    entry["projectId"] = proj_id
    entry["project_id"] = proj_id
    entry["isPinned"] = is_pin
    entry["is_pinned"] = is_pin
    entry["isCompleted"] = is_comp
    entry["is_completed"] = is_comp
    entry["sortOrder"] = sort_val
    entry["sort_order"] = sort_val
    entry["useCount"] = use_c
    entry["use_count"] = use_c
    entry["lastUsedAt"] = last_used
    entry["last_used_at"] = last_used
    entry["createdAt"] = resolved_created
    entry["created_at"] = resolved_created
    entry["updatedAt"] = resolved_updated
    entry["updated_at"] = resolved_updated
    entry["deletedAt"] = deleted_val
    entry["deleted_at"] = deleted_val
    entry["sourceEntryId"] = src_val
    entry["source_entry_id"] = src_val
    return entry


def _normalize_version_payload(raw_ver: dict[str, Any]) -> dict[str, Any]:
    ver = dict(raw_ver)
    eid_val = str(_get_field(ver, "entryId", "entry_id") or "")
    vnum_val = _safe_int(_get_field(ver, "versionNumber", "version_number", 1), default=1)
    note_val = _get_field(ver, "changeNote", "change_note")
    v_created = str(_get_field(ver, "createdAt", "created_at") or utc_now_iso())
    ver["title"] = str(ver.get("title") or "")
    ver["content"] = str(ver.get("content") or "")
    ver["entryId"] = eid_val
    ver["entry_id"] = eid_val
    ver["versionNumber"] = vnum_val
    ver["version_number"] = vnum_val
    if note_val is not None:
        note_str = str(note_val)
        ver["changeNote"] = note_str
        ver["change_note"] = note_str
    else:
        ver["changeNote"] = None
        ver["change_note"] = None
    ver["createdAt"] = v_created
    ver["created_at"] = v_created
    return ver


_RECORD_NORMALIZERS = {
    "project": _normalize_project_payload,
    "entry": _normalize_entry_payload,
    "version": _normalize_version_payload,
}


class StorageError(RuntimeError):
    """The server-side store is unavailable or damaged; the client payload is not at fault."""


def _open_stored_record(raw_payload: str, aead_key: bytes | None, kind: str, rec_id: str) -> tuple[dict[str, Any], bool]:
    """Decrypt and normalize one stored row, reporting damage as a server fault instead of a client error."""
    try:
        obj, was_encrypted = decrypt_db_record(raw_payload, aead_key, kind, rec_id)
    except Exception as exc:
        raise StorageError(f"Stored {kind} record {rec_id} cannot be read: {type(exc).__name__}") from exc
    if not isinstance(obj, dict):
        raise StorageError(f"Stored {kind} record {rec_id} is not a JSON object")
    normalizer = _RECORD_NORMALIZERS.get(kind)
    return (normalizer(obj) if normalizer else obj), was_encrypted


def _set_field(obj: dict[str, Any], camel_key: str, snake_key: str, value: Any) -> None:
    obj[camel_key] = value
    obj[snake_key] = value


def _touched(obj: dict[str, Any], updated_at: str, **fields: Any) -> dict[str, Any]:
    """Copy a record with a new updatedAt plus camelCase overrides mirrored to snake_case."""
    copy = dict(obj)
    _set_field(copy, "updatedAt", "updated_at", updated_at)
    for camel_key, value in fields.items():
        _set_field(copy, camel_key, _CAMEL_BOUNDARY_RE.sub("_", camel_key).lower(), value)
    return copy


def _is_system_project(proj: dict[str, Any]) -> bool:
    return proj.get("groupKindRaw") == "builtin-inbox" or bool(proj.get("isDefault", False))


def _is_deleted(obj: dict[str, Any]) -> bool:
    return obj.get("deletedAt") is not None


def _same_text(a: dict[str, Any], b: dict[str, Any]) -> bool:
    return a.get("content") == b.get("content") and a.get("title") == b.get("title")


def _incoming_records(incoming: dict[str, Any], key: str, normalizer: Any = dict) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for raw in incoming.get(key) or []:
        if isinstance(raw, dict) and raw.get("id"):
            record = normalizer(raw)
            record["id"] = str(record["id"])
            records.append(record)
    return records


class _NamespaceState:
    """In-memory view of one namespace; every write goes through put() so memory, disk and revision agree."""

    def __init__(self, conn: sqlite3.Connection, aead_key: bytes | None) -> None:
        self.conn = conn
        self.aead_key = aead_key
        self.projects: dict[str, tuple[str, dict[str, Any]]] = {}
        self.entries: dict[str, tuple[str, dict[str, Any]]] = {}
        self.versions_by_entry: dict[str, list[dict[str, Any]]] = {}
        self.version_ids: set[str] = set()
        self.default_project_id: str | None = None
        self.mutated = False
        self._legacy: dict[tuple[str, str], dict[str, Any]] = {}

        can_encrypt = aead_key is not None and AESGCM is not None
        for row in conn.execute("SELECT kind, id, updated_at, payload_json FROM kv_records"):
            kind, rec_id, updated_at = str(row["kind"]), str(row["id"]), str(row["updated_at"])
            obj, was_encrypted = _open_stored_record(row["payload_json"], aead_key, kind, rec_id)
            self._remember(kind, rec_id, updated_at, obj)
            if can_encrypt and not was_encrypted:
                self._legacy[(kind, rec_id)] = obj

    def _remember(self, kind: str, rec_id: str, updated_at: str, obj: dict[str, Any]) -> None:
        if kind == "project":
            self.projects[rec_id] = (updated_at, obj)
            if self.default_project_id is None and obj.get("isDefault"):
                self.default_project_id = rec_id
        elif kind == "entry":
            self.entries[rec_id] = (updated_at, obj)
        elif kind == "version":
            self.versions_by_entry.setdefault(str(obj.get("entryId") or ""), []).append(obj)
            self.version_ids.add(rec_id)

    def put(self, kind: str, rec_id: str, updated_at: str, obj: dict[str, Any]) -> None:
        self.conn.execute(
            "INSERT OR REPLACE INTO kv_records (kind, id, updated_at, payload_json) VALUES (?, ?, ?, ?)",
            (kind, rec_id, updated_at, encrypt_db_record(obj, self.aead_key, kind, rec_id)),
        )
        self._remember(kind, rec_id, updated_at, obj)
        self._legacy.pop((kind, rec_id), None)
        self.mutated = True

    def add_version(self, version: dict[str, Any]) -> None:
        """Versions are immutable: an id that already exists is never rewritten."""
        vid = str(version.get("id") or uuid.uuid4())
        if vid not in self.version_ids:
            norm_v = _normalize_version_payload(version)
            norm_v["id"] = vid
            self.put("version", vid, norm_v["createdAt"], norm_v)

    def next_version_number(self, entry_id: str) -> int:
        return max((v["versionNumber"] for v in self.versions_by_entry.get(entry_id, [])), default=0) + 1

    def has_version_text(self, entry_id: str, record: dict[str, Any]) -> bool:
        return any(_same_text(v, record) for v in self.versions_by_entry.get(entry_id, []))

    def snapshot_text(self, entry_id: str, record: dict[str, Any], note: str, created_at: str) -> None:
        self.add_version(
            {
                "entryId": entry_id,
                "versionNumber": self.next_version_number(entry_id),
                "title": record.get("title", ""),
                "content": record.get("content", ""),
                "changeNote": note,
                "createdAt": created_at or utc_now_iso(),
            }
        )

    def snapshot_server_text(self, entry_id: str, note: str) -> bool:
        """Keep the server text that is about to be displaced, unless history already contains it."""
        updated_at, record = self.entries[entry_id]
        if self.has_version_text(entry_id, record):
            return False
        self.snapshot_text(entry_id, record, note, updated_at)
        return True

    def commit_revision(self) -> int:
        """Encrypt leftover plaintext rows and advance the revision when anything changed."""
        for (kind, rec_id), obj in self._legacy.items():
            self.conn.execute(
                "UPDATE kv_records SET payload_json = ? WHERE kind = ? AND id = ?",
                (encrypt_db_record(obj, self.aead_key, kind, rec_id), kind, rec_id),
            )
        revision = get_sync_revision(self.conn)
        if self.mutated:
            revision += 1
            self.conn.execute(
                "INSERT OR REPLACE INTO meta (key, value) VALUES ('sync_revision', ?)",
                (str(revision),),
            )
        return revision

    def envelope(self, revision: int) -> dict[str, Any]:
        def ordered(pairs: Any) -> list[dict[str, Any]]:
            return [obj for _, obj in sorted(pairs, key=lambda p: (parse_iso_epoch_ms(p[0]) or 0, str(p[1].get("id") or "")))]

        versions = [(v["createdAt"], v) for group in self.versions_by_entry.values() for v in group]
        return build_envelope(revision, ordered(self.projects.values()), ordered(self.entries.values()), ordered(versions))


def build_envelope(
    revision: int,
    projects: list[dict[str, Any]],
    entries: list[dict[str, Any]],
    versions: list[dict[str, Any]],
    device_id: str = "promptpanel-sync-server",
) -> dict[str, Any]:
    now_iso = utc_now_iso()
    return {
        "schemaVersion": SCHEMA_VERSION,
        "revision": revision,
        "serverRevision": revision,
        "serverTime": now_iso,
        "deviceId": device_id,
        "exportedAt": now_iso,
        "projects": projects,
        "entries": entries,
        "versions": versions,
    }


def _merge_usage(server_entry: dict[str, Any], entry: dict[str, Any]) -> tuple[int, str | None]:
    """Usage counters only ever grow, whichever side wins the text."""
    return (
        max(server_entry["useCount"], entry["useCount"]),
        _pick_newer_iso(server_entry.get("lastUsedAt"), entry.get("lastUsedAt")),
    )


def _force_overwrite(
    state: _NamespaceState,
    projects: list[dict[str, Any]],
    entries: list[dict[str, Any]],
    versions: list[dict[str, Any]],
    stats: dict[str, int],
) -> None:
    """Make the namespace match the client; displaced text is still kept in version history."""
    now_iso = utc_now_iso()

    def outranking(record: dict[str, Any], existing: tuple[str, dict[str, Any]] | None) -> str:
        """The forced state must also win against devices that still hold the previous server state."""
        if existing is None or _is_iso_newer(record["updatedAt"], existing[0]):
            return record["updatedAt"]
        return _bump_iso_timestamp(existing[0])

    for proj in projects:
        proj = _touched(proj, outranking(proj, state.projects.get(proj["id"])))
        if _is_system_project(proj):
            _set_field(proj, "deletedAt", "deleted_at", None)
        if proj["id"] in state.projects:
            stats["projectsUpdated"] += 1
        elif not _is_deleted(proj):
            stats["projectsCreated"] += 1
        state.put("project", proj["id"], proj["updatedAt"], proj)
    kept_projects = {p["id"] for p in projects}
    for pid, (srv_updated, srv_proj) in list(state.projects.items()):
        if pid not in kept_projects and not _is_system_project(srv_proj) and not _is_deleted(srv_proj):
            deleted_at = _bump_iso_timestamp(srv_updated)
            state.put("project", pid, deleted_at, _touched(srv_proj, deleted_at, deletedAt=now_iso))

    for version in versions:
        state.add_version(version)

    for entry in entries:
        eid = entry["id"]
        entry = _touched(entry, outranking(entry, state.entries.get(eid)))
        if eid in state.entries:
            if not _same_text(state.entries[eid][1], entry):
                state.snapshot_server_text(eid, "强制覆盖前版本自动留存")
            stats["entriesUpdated"] += 1
        elif not _is_deleted(entry):
            stats["entriesCreated"] += 1
        state.put("entry", eid, entry["updatedAt"], entry)
    kept_entries = {e["id"] for e in entries}
    for eid, (srv_updated, srv_entry) in list(state.entries.items()):
        if eid not in kept_entries and not _is_deleted(srv_entry):
            state.snapshot_server_text(eid, "强制覆盖前版本自动留存")
            deleted_at = _bump_iso_timestamp(srv_updated)
            state.put("entry", eid, deleted_at, _touched(srv_entry, deleted_at, deletedAt=now_iso))


def _merge_projects(
    state: _NamespaceState, projects: list[dict[str, Any]], block_deletes: bool, stats: dict[str, int]
) -> dict[str, str]:
    """Last-writer-wins for projects. Returns {duplicate default project id: canonical id}."""
    remapped: dict[str, str] = {}
    for proj in projects:
        pid, inc_updated = proj["id"], proj["updatedAt"]
        existing = state.projects.get(pid)
        if existing is None:
            if proj["isDefault"] and state.default_project_id and state.default_project_id != pid:
                remapped[pid] = state.default_project_id
                continue
            if _is_system_project(proj):
                _set_field(proj, "deletedAt", "deleted_at", None)
            state.put("project", pid, inc_updated, proj)
            if not _is_deleted(proj):
                stats["projectsCreated"] += 1
            continue
        srv_updated, srv_proj = existing
        if not _is_iso_newer(inc_updated, srv_updated):
            continue
        is_deletion = _is_deleted(proj) and not _is_deleted(srv_proj)
        if is_deletion and (block_deletes or _is_system_project(srv_proj)):
            healed_at = _bump_iso_timestamp(inc_updated)
            state.put("project", pid, healed_at, _touched(srv_proj, healed_at, deletedAt=None))
            stats["protectedProjects"] += 1
        else:
            state.put("project", pid, inc_updated, proj)
            stats["projectsUpdated"] += 1
    return remapped


def _merge_entry(
    state: _NamespaceState, entry: dict[str, Any], block_deletes: bool, remote_device: str, stats: dict[str, int]
) -> None:
    eid, inc_updated = entry["id"], entry["updatedAt"]
    existing = state.entries.get(eid)
    if existing is None:
        state.put("entry", eid, inc_updated, entry)
        stats["entriesCreated"] += 1
        if not state.versions_by_entry.get(eid):
            state.add_version(
                {
                    "id": f"{eid}-v1",
                    "entryId": eid,
                    "versionNumber": 1,
                    "title": entry["title"],
                    "content": entry["content"],
                    "changeNote": f"初始同步 ({remote_device})",
                    "createdAt": entry["createdAt"],
                }
            )
        return

    srv_updated, server_entry = existing
    has_diff = not _same_text(server_entry, entry)
    use_count, last_used = _merge_usage(server_entry, entry)

    if not _is_iso_newer(inc_updated, srv_updated):
        # The server text wins, also on an exact timestamp tie: keep the losing text as history.
        if has_diff and not state.has_version_text(eid, entry):
            state.snapshot_text(eid, entry, f"并发历史版本自动留存 ({remote_device})", inc_updated)
            stats["conflictsPreserved"] += 1
        if use_count > server_entry["useCount"] or (
            last_used is not None and _is_iso_newer(last_used, server_entry.get("lastUsedAt"))
        ):
            merged = _touched(server_entry, server_entry["updatedAt"], useCount=use_count, lastUsedAt=last_used)
            state.put("entry", eid, srv_updated, merged)
        return

    is_deletion = _is_deleted(entry) and not _is_deleted(server_entry)
    if has_diff or is_deletion:
        note = "服务端删除前版本自动留存" if is_deletion else "服务端合并前版本自动留存"
        if state.snapshot_server_text(eid, note):
            stats["conflictsPreserved"] += 1

    is_completed_todo = server_entry["isCompleted"] or entry["isCompleted"]
    if is_deletion and block_deletes and not is_completed_todo:
        healed_at = _bump_iso_timestamp(inc_updated)
        healed = _touched(server_entry, healed_at, deletedAt=None, useCount=use_count, lastUsedAt=last_used)
        state.put("entry", eid, healed_at, healed)
        stats["protectedEntries"] += 1
        return

    state.put("entry", eid, inc_updated, _touched(entry, inc_updated, useCount=use_count, lastUsedAt=last_used))
    stats["entriesUpdated"] += 1


def _reconcile_orphans(state: _NamespaceState, stats: dict[str, int]) -> None:
    """Revive deleted system projects that still hold entries; move other orphans to the default project."""
    active = [(pid, proj) for pid, (_, proj) in state.projects.items() if not _is_deleted(proj)]
    fallback = next((pid for pid, proj in active if proj.get("isDefault")), active[0][0] if active else None)

    for eid, (entry_updated, entry) in list(state.entries.items()):
        if _is_deleted(entry):
            continue
        pid = entry["projectId"]
        parent = state.projects.get(pid)
        if parent is not None:
            proj_updated, proj = parent
            if not _is_deleted(proj):
                continue
            if _is_system_project(proj):
                revived_at = _bump_iso_timestamp(proj_updated)
                state.put("project", pid, revived_at, _touched(proj, revived_at, deletedAt=None))
                stats["protectedProjects"] += 1
                continue
        if fallback and fallback != pid:
            moved_at = _bump_iso_timestamp(entry_updated)
            state.put("entry", eid, moved_at, _touched(entry, moved_at, projectId=fallback))
            stats["orphansMigrated"] += 1


def _merge_versions(state: _NamespaceState, versions: list[dict[str, Any]]) -> None:
    for raw_version in versions:
        if raw_version["id"] in state.version_ids:
            continue
        version = _normalize_version_payload(raw_version)
        eid = version["entryId"]
        if not eid:
            continue
        taken = any(v["versionNumber"] == version["versionNumber"] for v in state.versions_by_entry.get(eid, []))
        if taken:
            if state.has_version_text(eid, version):
                continue
            _set_field(version, "versionNumber", "version_number", state.next_version_number(eid))
        state.add_version(version)


def merge_envelope_into_db(
    conn: sqlite3.Connection,
    incoming: dict[str, Any],
    aead_key: bytes | None = None,
    db_path: Path | None = None,
    namespace: str | None = None,
) -> tuple[dict[str, int], dict[str, Any]]:
    if not isinstance(incoming, dict):
        raise ValueError("Sync envelope root must be a JSON object")
    for collection_key in ("projects", "entries", "versions"):
        collection_val = incoming.get(collection_key, [])
        if collection_val is not None and not isinstance(collection_val, list):
            raise ValueError(f"Sync envelope field '{collection_key}' must be a JSON array")

    stats = {
        "projectsCreated": 0,
        "projectsUpdated": 0,
        "entriesCreated": 0,
        "entriesUpdated": 0,
        "conflictsPreserved": 0,
        "protectedEntries": 0,
        "protectedProjects": 0,
        "orphansMigrated": 0,
    }
    remote_device = str(_get_field(incoming, "deviceId", "device_id") or "remote-client")
    allow_mass_delete = _safe_bool(_get_field(incoming, "allowMassDelete", "allow_mass_delete")) or _safe_bool(
        _get_field(incoming, "massDeleteConfirmed", "mass_delete_confirmed")
    )
    force_overwrite = _safe_bool(_get_field(incoming, "forceOverwrite", "force_overwrite"))
    projects = _incoming_records(incoming, "projects", _normalize_project_payload)
    entries = _incoming_records(incoming, "entries", _normalize_entry_payload)
    versions = _incoming_records(incoming, "versions")  # normalized on insert: most are already known

    with conn:
        # Take the write lock before reading, so no other writer can slip in between read and merge.
        conn.execute("BEGIN IMMEDIATE")
        state = _NamespaceState(conn, aead_key)

        # Mass-deletion breaker. Completed todos are excluded so clearing them never resurrects them.
        active = {
            eid: updated_at
            for eid, (updated_at, obj) in state.entries.items()
            if not _is_deleted(obj) and not obj["isCompleted"]
        }
        deleting = sum(
            1
            for entry in entries
            if entry["id"] in active
            and _is_deleted(entry)
            and not entry["isCompleted"]
            and _is_iso_newer(entry["updatedAt"], active[entry["id"]])
        )
        block_deletes = not allow_mass_delete and (
            (deleting >= MASS_DELETE_MIN_COUNT and deleting / max(len(active), 1) >= MASS_DELETE_RATIO_THRESHOLD)
            or (len(active) >= 2 and deleting == len(active))
        )

        # Single deletions are already covered by version history; copying the whole database for each
        # one would also rotate the guard backups that matter out of the retention window.
        if db_path is not None and namespace is not None:
            if force_overwrite:
                try:
                    rotate_namespace_backup(db_path, namespace, is_guard=True, min_interval=0)
                except (OSError, sqlite3.Error) as exc:
                    raise StorageError(f"Refusing to force-overwrite without a guard backup: {exc}") from exc
            elif block_deletes or deleting >= MASS_DELETE_MIN_COUNT:
                try_rotate_backup(db_path, namespace, is_guard=True)

        if force_overwrite:
            _force_overwrite(state, projects, entries, versions, stats)
        else:
            # Real history first, so text it already contains is not snapshotted a second time.
            _merge_versions(state, versions)
            remapped = _merge_projects(state, projects, block_deletes, stats)
            for entry in entries:
                if entry["projectId"] in remapped:
                    _set_field(entry, "projectId", "project_id", remapped[entry["projectId"]])
                _merge_entry(state, entry, block_deletes, remote_device, stats)
            _reconcile_orphans(state, stats)
        revision = state.commit_revision()

    return stats, state.envelope(revision)


class RequestError(Exception):
    """Aborts request processing with a JSON error response."""

    def __init__(self, status: int, message: str, retry_after: int | None = None) -> None:
        super().__init__(message)
        self.status = status
        self.message = message
        self.retry_after = retry_after


SYNC_PATHS = ("/", "/sync", "/v1/sync", "/v1/promptpanel")
RELEASE_DOWNLOADS = {
    "/download/android": ("androidApk", "application/vnd.android.package-archive"),
    "/v1/update/download/android.apk": ("androidApk", "application/vnd.android.package-archive"),
    "/download/macos": ("macosZip", "application/zip"),
    "/v1/update/download/macos.zip": ("macosZip", "application/zip"),
    "/download/dmg": ("macosDmg", "application/x-apple-diskimage"),
    "/v1/update/download/macos.dmg": ("macosDmg", "application/x-apple-diskimage"),
}


def _gunzip_bounded(data: bytes) -> bytes:
    try:
        with gzip.GzipFile(fileobj=io.BytesIO(data)) as gz_file:
            decompressed = gz_file.read(MAX_BODY_BYTES + 1)
    except Exception as exc:
        raise RequestError(HTTPStatus.BAD_REQUEST, f"Invalid gzip payload: {exc}") from exc
    if len(decompressed) > MAX_BODY_BYTES:
        raise RequestError(
            HTTPStatus.REQUEST_ENTITY_TOO_LARGE, f"Decompressed gzip payload exceeds max {MAX_BODY_BYTES} bytes"
        )
    return decompressed


class SyncRequestHandler(BaseHTTPRequestHandler):
    server_version = f"PromptPanelSync/{SERVER_VERSION}"
    timeout = 15
    _response_started = False

    def _resolve_client_ip(self) -> str:
        peer_ip = self.client_address[0] if self.client_address else "unknown"
        if peer_ip in TRUSTED_PROXIES and getattr(self, "headers", None):
            real_ip = (self.headers.get("X-Real-IP") or "").strip()
            if real_ip:
                return real_ip
            # Proxies append to X-Forwarded-For, so only the right-hand side is trustworthy.
            for hop in reversed((self.headers.get("X-Forwarded-For") or "").split(",")):
                hop = hop.strip()
                if hop and hop not in TRUSTED_PROXIES:
                    return hop
        return peer_ip

    def log_message(self, fmt: str, *args: Any) -> None:
        log_event(fmt % args, client=self._resolve_client_ip())

    def _send_cors_headers(self) -> None:
        if CORS_ORIGIN:
            self.send_header("Access-Control-Allow-Origin", CORS_ORIGIN)
            if CORS_ORIGIN != "*":
                self.send_header("Vary", "Origin")

    def _authenticate(self) -> tuple[str, bytes]:
        """Return (namespace, key). Failures count towards the per-IP limit on every endpoint."""
        client_ip = self._resolve_client_ip()
        limited = RequestError(
            HTTPStatus.TOO_MANY_REQUESTS,
            "Too many authentication failures, please retry later",
            retry_after=AUTH_FAIL_WINDOW_SEC,
        )
        if _is_auth_rate_limited(client_ip):
            raise limited
        ok, namespace, aead_key, err = verify_and_derive_namespace(self.headers.get("Authorization"))
        if not ok or not namespace or aead_key is None:
            if _record_auth_failure(client_ip):
                raise limited
            raise RequestError(HTTPStatus.UNAUTHORIZED, err or "Unauthorized")
        return namespace, aead_key

    def _send_json(self, status: int, payload: dict[str, Any], extra_headers: dict[str, str] | None = None) -> None:
        raw = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        use_gzip = "gzip" in self.headers.get("Accept-Encoding", "") and len(raw) > 1024
        # An encrypted payload is already compressed; level 1 is enough to undo the base64 overhead.
        body = gzip.compress(raw, compresslevel=1 if "cipher" in payload else 6) if use_gzip else raw

        try:
            self._response_started = True
            self.send_response(status)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("X-PromptPanel-Schema", str(SCHEMA_VERSION))
            self._send_cors_headers()
            if use_gzip:
                self.send_header("Content-Encoding", "gzip")
            for k, v in (extra_headers or {}).items():
                self.send_header(k, v)
            self.end_headers()
            self.wfile.write(body)
        except (BrokenPipeError, ConnectionResetError):
            return

    def _dispatch(self, handler: Any) -> None:
        """Single place where failures become responses; storage faults are 5xx so clients retry them."""
        _record_metric("requestsTotal")
        parsed = urlparse(self.path)
        try:
            handler(parsed.path.rstrip("/") or "/", parse_qs(parsed.query))
            return
        except (ConnectionError, TimeoutError):  # the client went away or stalled
            self.close_connection = True
            return
        except RequestError as exc:
            error = exc
        except (sqlite3.Error, OSError) as exc:
            log_event(f"storage unavailable: {type(exc).__name__}: {exc}", level="error")
            error = RequestError(HTTPStatus.SERVICE_UNAVAILABLE, "Storage temporarily unavailable", retry_after=5)
        except StorageError as exc:
            log_event(f"storage fault: {exc}", level="error")
            error = RequestError(HTTPStatus.INTERNAL_SERVER_ERROR, str(exc))
        except Exception as exc:
            log_event(f"unhandled {type(exc).__name__}: {exc}\n{traceback.format_exc()}", level="error")
            error = RequestError(HTTPStatus.INTERNAL_SERVER_ERROR, "Internal server error")
        _record_metric("syncErrorsTotal")
        if self._response_started:
            self.close_connection = True
            return
        headers = {"Retry-After": str(error.retry_after)} if error.retry_after is not None else None
        self._send_json(error.status, {"error": error.message}, extra_headers=headers)

    def do_OPTIONS(self) -> None:
        try:
            self.send_response(HTTPStatus.NO_CONTENT)
            self.send_header("Content-Length", "0")
            self.send_header("Allow", "GET, POST, OPTIONS")
            if CORS_ORIGIN:
                self._send_cors_headers()
                self.send_header("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
                self.send_header(
                    "Access-Control-Allow-Headers",
                    "Authorization, Content-Type, Content-Encoding, If-Match, X-PromptPanel-Cipher",
                )
                self.send_header("Access-Control-Expose-Headers", "ETag, X-PromptPanel-Revision")
                self.send_header("Access-Control-Max-Age", "86400")
            self.end_headers()
        except (BrokenPipeError, ConnectionResetError):
            return

    def do_GET(self) -> None:
        self._dispatch(self._route_get)

    def do_POST(self) -> None:
        self._dispatch(self._route_post)

    def _route_get(self, path: str, query: dict[str, list[str]]) -> None:
        if path in ("/health", "/v1/health"):
            self._handle_health()
        elif path in ("/update", "/v1/update"):
            force = query.get("force", ["0"])[0] in ("1", "true", "yes")
            manifest = _manifest_for_client(self._release_manifest(force), self.headers.get("User-Agent", ""))
            self._send_json(HTTPStatus.OK, manifest, extra_headers={"Vary": "User-Agent, Accept-Encoding"})
        elif path in RELEASE_DOWNLOADS:
            self._handle_release_download(*RELEASE_DOWNLOADS[path])
        elif path in SYNC_PATHS:
            self._handle_sync_get(query)
        else:
            raise RequestError(HTTPStatus.NOT_FOUND, "Not found")

    def _handle_health(self) -> None:
        namespace: str | None = None
        counts = (0, 0, 0)
        # Anonymous probes stay free; a presented token is subject to the same limit as /v1/sync,
        # otherwise this endpoint would be an unlimited token oracle.
        if self.headers.get("Authorization"):
            try:
                namespace, _ = self._authenticate()
            except RequestError as exc:
                if exc.status == HTTPStatus.TOO_MANY_REQUESTS:
                    raise
            else:
                counts = count_namespace_stats(namespace_db_path(namespace))
        storage_ok = check_storage_writable()
        self._send_json(
            HTTPStatus.OK if storage_ok else HTTPStatus.SERVICE_UNAVAILABLE,
            {
                "status": "ok" if storage_ok else "degraded",
                "service": "promptpanel-sync-server",
                "version": SERVER_VERSION,
                "schemaVersion": SCHEMA_VERSION,
                "encryption": "aes-256-gcm+gzip (HKDF-SHA256)" if AESGCM is not None else "none",
                "atRestEncrypted": AESGCM is not None,
                "storageWritable": storage_ok,
                "uptimeSeconds": int(max(0.0, time.monotonic() - _SERVER_START_MONOTONIC)),
                "authenticated": namespace is not None,
                "namespace": namespace[:12] if namespace else None,
                "projectCount": counts[0],
                "entryCount": counts[1],
                "versionCount": counts[2],
                "metrics": _snapshot_metrics(),
                "serverTime": utc_now_iso(),
            },
        )

    @staticmethod
    def _release_manifest(force: bool = False) -> dict[str, Any]:
        try:
            return resolve_latest_release_manifest(force_refresh=force)
        except RuntimeError as exc:
            raise RequestError(HTTPStatus.BAD_GATEWAY, str(exc)) from exc

    def _handle_release_download(self, manifest_key: str, content_type: str) -> None:
        asset_info = self._release_manifest().get(manifest_key)
        if not isinstance(asset_info, dict) or not asset_info.get("name"):
            raise RequestError(HTTPStatus.NOT_FOUND, "Requested platform release asset not found")
        try:
            cached_file = ensure_cached_release_asset(asset_info)
        except Exception as exc:
            raise RequestError(HTTPStatus.BAD_GATEWAY, f"Release asset download failed: {exc}") from exc

        with cached_file.open("rb") as f:
            self._response_started = True
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(os.fstat(f.fileno()).st_size))
            self.send_header("Content-Disposition", f'attachment; filename="{cached_file.name}"')
            if asset_info.get("sha256"):
                self.send_header("X-PromptPanel-SHA256", str(asset_info["sha256"]))
            self.end_headers()
            shutil.copyfileobj(f, self.wfile, 65536)

    def _send_envelope(
        self,
        status: int,
        envelope: dict[str, Any],
        namespace: str,
        aead_key: bytes,
        encrypt: bool,
        stats: dict[str, int] | None = None,
    ) -> None:
        revision = envelope["revision"]
        headers = {
            "X-PromptPanel-Namespace": namespace[:12],
            "X-PromptPanel-Revision": str(revision),
            "ETag": f'"rev-{revision}"',
        }
        if stats is not None:
            headers["X-PromptPanel-Merge-Stats"] = json.dumps(stats)
        if encrypt:
            envelope = encrypt_wire_envelope(envelope, aead_key)
            if AESGCM is not None:
                headers["X-PromptPanel-Cipher"] = "aes-256-gcm+gzip"
        self._send_json(status, envelope, extra_headers=headers)

    def _wants_wire_cipher(self) -> bool:
        return "aes-256-gcm" in self.headers.get("X-PromptPanel-Cipher", "").lower()

    def _handle_sync_get(self, query: dict[str, list[str]]) -> None:
        namespace, aead_key = self._authenticate()
        try:
            since_rev: int | None = int(query.get("since_revision", [""])[0].strip())
        except ValueError:
            since_rev = None
        _record_metric("syncGetTotal")

        db_path = namespace_db_path(namespace)
        if not db_path.exists():
            # Reading never creates a tenant database; the first push does.
            if not has_tenant_capacity():
                raise RequestError(HTTPStatus.FORBIDDEN, "Tenant capacity limit reached")
            envelope = build_envelope(0, [], [], [])
            if since_rev == 0:
                envelope["unchanged"] = True
        else:
            with sync_slot(), get_namespace_lock(namespace):
                conn = init_namespace_db(db_path)
                try:
                    revision = get_sync_revision(conn)
                    if since_rev == revision:
                        envelope = build_envelope(revision, [], [], [])
                        envelope["unchanged"] = True
                    else:
                        envelope = load_envelope_from_db(conn, aead_key=aead_key)
                finally:
                    conn.close()
        self._send_envelope(HTTPStatus.OK, envelope, namespace, aead_key, self._wants_wire_cipher())

    def _read_json_body(self) -> dict[str, Any]:
        try:
            content_length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            raise RequestError(HTTPStatus.BAD_REQUEST, "Malformed Content-Length header") from None
        if content_length <= 0 or content_length > MAX_BODY_BYTES:
            raise RequestError(
                HTTPStatus.REQUEST_ENTITY_TOO_LARGE if content_length > MAX_BODY_BYTES else HTTPStatus.BAD_REQUEST,
                f"Invalid Content-Length (max {MAX_BODY_BYTES} bytes)",
            )
        try:
            raw_body = self.rfile.read(content_length)
        except OSError as exc:
            raise RequestError(HTTPStatus.BAD_REQUEST, f"Failed to read request body: {exc}") from exc
        if len(raw_body) != content_length:
            raise RequestError(HTTPStatus.BAD_REQUEST, "Truncated request body")
        if self.headers.get("Content-Encoding", "").lower() == "gzip":
            raw_body = _gunzip_bounded(raw_body)
        try:
            payload = json.loads(raw_body.decode("utf-8"))
        except (ValueError, RecursionError) as exc:
            raise RequestError(HTTPStatus.BAD_REQUEST, f"Invalid JSON payload: {exc}") from exc
        if not isinstance(payload, dict):
            raise RequestError(HTTPStatus.BAD_REQUEST, "Sync envelope root must be a JSON object")
        return payload

    def _expected_revision(self, incoming: dict[str, Any]) -> int | None:
        raw = _get_field(incoming, "expectedRevision", "expected_revision")
        if raw is None:
            raw = (self.headers.get("If-Match") or "").strip().strip("\"'")
            if raw.startswith("rev-"):
                raw = raw[4:]
        text = str(raw).strip()
        if text in ("", "*"):
            return None
        try:
            return int(text)
        except ValueError:
            raise RequestError(HTTPStatus.BAD_REQUEST, "Invalid expectedRevision / If-Match revision") from None

    def _route_post(self, path: str, _query: dict[str, list[str]]) -> None:
        if path not in SYNC_PATHS:
            raise RequestError(HTTPStatus.NOT_FOUND, "Not found")
        namespace, aead_key = self._authenticate()
        raw_incoming = self._read_json_body()
        try:
            incoming, was_encrypted = decrypt_wire_envelope(raw_incoming, aead_key)
        except ValueError as exc:
            raise RequestError(HTTPStatus.BAD_REQUEST, str(exc)) from exc
        expected = self._expected_revision(incoming)
        strict = _safe_bool(_get_field(incoming, "strictConflict", "strict_conflict"))
        force = _safe_bool(_get_field(incoming, "forceOverwrite", "force_overwrite"))
        encrypt = was_encrypted or self._wants_wire_cipher()
        _record_metric("syncPostTotal")

        # Locks cover database work only. Responses are sent after release, so a slow client
        # cannot stall other devices of the same namespace.
        db_path = namespace_db_path(namespace)
        stats: dict[str, int] | None = None
        with sync_slot(), get_namespace_lock(namespace):
            conn = open_tenant_db(db_path)
            try:
                current = get_sync_revision(conn)
                stale = expected is not None and expected != current
                if stale and strict and not force:
                    envelope = load_envelope_from_db(conn, aead_key=aead_key)
                    envelope.update(
                        conflict=True,
                        expectedRevision=expected,
                        error=f"Revision conflict: expected {expected}, server is at {current}",
                    )
                else:
                    try:
                        stats, envelope = merge_envelope_into_db(
                            conn, incoming, aead_key=aead_key, db_path=db_path, namespace=namespace
                        )
                    except (ValueError, TypeError) as exc:
                        raise RequestError(HTTPStatus.BAD_REQUEST, str(exc)) from exc
                    if stale:
                        envelope["rebased"] = True
            finally:
                conn.close()
            if stats is not None:
                try_rotate_backup(db_path, namespace)

        if stats is None:
            self._send_envelope(HTTPStatus.CONFLICT, envelope, namespace, aead_key, encrypt)
            return
        _record_metric("conflictsPreservedTotal", stats["conflictsPreserved"])
        _record_metric("massDeletionsProtectedTotal", stats["protectedEntries"] + stats["protectedProjects"])
        self._send_envelope(HTTPStatus.OK, envelope, namespace, aead_key, encrypt, stats)


class PromptPanelThreadingHTTPServer(ThreadingHTTPServer):
    allow_reuse_address = True
    # Non-daemon threads let server_close() wait for in-flight requests on shutdown.
    daemon_threads = False
    request_queue_size = 64

    def __init__(self, *args: Any, **kwargs: Any) -> None:
        self._connection_slots = threading.BoundedSemaphore(MAX_CONNECTIONS)
        super().__init__(*args, **kwargs)

    def process_request(self, request: Any, client_address: Any) -> None:
        if not self._connection_slots.acquire(blocking=False):
            log_event("connection limit reached, dropping connection", level="warning")
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self._connection_slots.release()
            raise

    def process_request_thread(self, request: Any, client_address: Any) -> None:
        try:
            super().process_request_thread(request, client_address)
        finally:
            self._connection_slots.release()

    def handle_error(self, request: Any, client_address: Any) -> None:
        _, exc_val, _ = sys.exc_info()
        if isinstance(exc_val, (ConnectionResetError, BrokenPipeError, ConnectionAbortedError, TimeoutError)):
            client_host = client_address[0] if isinstance(client_address, tuple) and client_address else str(client_address)
            log_event(f"client disconnected: {type(exc_val).__name__}", client=client_host)
            return
        super().handle_error(request, client_address)


def main() -> None:
    if AESGCM is None:
        if not ALLOW_PLAINTEXT:
            sys.stderr.write(
                "FATAL: Python package 'cryptography' is missing, so data could not be encrypted.\n"
                "Install it (apt install python3-cryptography, or pip install -r requirements.txt), "
                "or set PP_SYNC_ALLOW_PLAINTEXT=1 to accept plaintext storage.\n"
            )
            sys.exit(1)
        log_event("running without encryption because PP_SYNC_ALLOW_PLAINTEXT is set", level="warning")
    os.umask(0o077)
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    (DATA_DIR / "namespaces").mkdir(parents=True, exist_ok=True)
    (DATA_DIR / "backups").mkdir(parents=True, exist_ok=True)
    if not check_storage_writable():
        sys.stderr.write(f"FATAL:PP_SYNC_DATA_DIR={DATA_DIR} is not writable\n")
        sys.exit(1)

    server = PromptPanelThreadingHTTPServer((HOST, PORT), SyncRequestHandler)
    shutdown_initiated = threading.Event()

    def _handle_shutdown_signal(signum: int, _frame: Any) -> None:
        if shutdown_initiated.is_set():
            return
        shutdown_initiated.set()
        sig_name = signal.Signals(signum).name if signum in signal.Signals._value2member_map_ else str(signum)
        print(f"Received {sig_name}, draining in-flight sync requests before shutdown...", flush=True)
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGTERM, _handle_shutdown_signal)
    signal.signal(signal.SIGINT, _handle_shutdown_signal)

    print(
        f"PromptPanel Sync Server v{SERVER_VERSION} listening on {HOST}:{PORT} "
        f"(data_dir={DATA_DIR}, allowlist_count={len(ALLOWED_TOKENS)})",
        flush=True,
    )
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()
        print("PromptPanel Sync Server stopped cleanly.", flush=True)


if __name__ == "__main__":
    main()
