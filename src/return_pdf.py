"""Read-only native PDF export for the reMarkable Wi-Fi bridge (Python 3.9+).

The tablet renders the saved document including its ink. Files are independent
snapshots. We never write to the tablet and never replace any existing file.
"""
import progress
import datetime
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import shutil
import socket
import stat
import tempfile
import time
import unicodedata
from collections import deque

_ID = re.compile(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,127}")
_MAX_EXPORT = 1024 * 1024 * 1024
_BLOCK = 256 * 1024
_UNKNOWN_REVISION_INTERVAL = 1800
_USB = "10.11.99.1"


class _ExportError(Exception):
    """Safe-to-display description without paths, document data or credentials."""


def _title(value):
    value = unicodedata.normalize("NFC", str(value)).strip()
    chars = ("_" if x in '/\\:' or not x.isprintable() else x for x in value)
    value = re.sub(r"(?i)\.pdf$", "", "".join(chars)).strip(" .")
    # Leave ample room for the timestamp, hash and UTF-8 NFD expansion on macOS.
    return unicodedata.normalize("NFD", value).encode("utf-8", "replace")[:150].decode("utf-8", "ignore").strip() or "Document"


def _listing(conn, folder=""):
    code, body = conn.call("GET", "/documents/" + folder)
    if code != 200:
        raise _ExportError("EXPORT_LIST_HTTP_%d" % code)
    try:
        rows = json.loads(body)
    except (TypeError, ValueError):
        raise _ExportError("EXPORT_LIST_PARSE")
    if not isinstance(rows, list):
        raise _ExportError("EXPORT_LIST_FORMAT")
    for row in rows:
        if not isinstance(row, dict):
            continue
        f = {k.lower(): v for k, v in row.items()}
        uid = f.get("id")
        if not isinstance(uid, str) or not _ID.fullmatch(uid):
            continue
        if f.get("deleted") or str(f.get("parent", "")).lower() == "trash":
            continue
        title = f.get("visiblename") or f.get("vissiblename") or uid
        kind = str(f.get("type", "")).casefold()
        if "collection" in kind or kind == "folder":
            if str(title).strip().casefold() not in ("trash", "废纸篓", "回收站"):
                yield uid, None
            continue
        if str(f.get("filetype") or "").lower() not in ("", "pdf", "application/pdf"):
            continue
        if kind not in ("documenttype", "document", "pdf", ""):
            continue
        # 'ModifiedClient' is present on many firmwares, 'Version' on others.
        revision = {k: f[k] for k in ("modifiedclient", "modified", "lastmodified",
                                     "modifiedtime", "updatedat", "version", "revision")
                    if k in f and f[k] not in (None, "", 0, "0")}
        stamp = hashlib.sha256(json.dumps(revision, sort_keys=True).encode()).hexdigest() if revision else ""
        yield uid, (_title(title), stamp)


def _locate(conn, requested, explicit, notify):
    """Find moved PDFs by their original identities, never by a similar title."""
    found = {}
    queue, visited = deque([""]), set()
    limit = 128 if explicit else 24
    try:
        while queue and len(visited) < limit:
            folder = queue.popleft()
            if folder in visited:
                continue
            visited.add(folder)
            for uid, item in _listing(conn, folder):
                if item is None:
                    queue.append(uid)
                elif uid in requested:
                    found[uid] = item
            if requested.issubset(found):
                break
        if requested - found.keys() and queue:
            notify("PULL_LIMIT", "")
        return found
    finally:
        # Listing a subfolder also changes where the next native upload goes.
        if len(visited) > 1:
            code, _ = conn.call("GET", "/documents/")
            if code != 200:
                raise _ExportError("EXPORT_LIST_RESET")


class _HTTP(http.client.HTTPConnection):
    def __init__(self, path):
        super().__init__(_USB, timeout=180)
        self.path = path

    def connect(self):
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(self.timeout)
        self.sock.connect(self.path)


def _stream(conn, uid, out, available):
    """Bind each export to the existing verified SSH session and private socket."""
    for route in ("pdf", "placeholder"):
        url = "/download/%s/%s" % (uid, route)
        conn.check()
        client = _HTTP(conn.sock)
        try:
            client.request("GET", url, headers={"Accept": "application/pdf, */*",
                           "Connection": "close", "Referer": "http://" + _USB + "/"})
            response = client.getresponse()
            if response.status in (404, 405) and route == "pdf":
                # Older native Web UIs call the same rendered PDF route 'placeholder'.
                continue
            if response.status != 200:
                return response.status
            mime = response.getheader("Content-Type", "").split(";")[0].strip().lower()
            if mime not in ("application/pdf", "application/octet-stream", "binary/octet-stream", ""):
                raise _ExportError("EXPORT_FORMAT")
            expected = response.length
            if expected is not None and expected > available:
                raise _ExportError("EXPORT_SPACE")
            while True:
                chunk = response.read(_BLOCK)
                if not chunk:
                    break
                if out.tell() + len(chunk) > available:
                    raise _ExportError("EXPORT_SPACE")
                out.write(chunk)
                progress.report("download", out.tell(), expected)
            if expected is not None and out.tell() != expected:
                raise _ExportError("EXPORT_INCOMPLETE")
            return 200
        finally:
            client.close()


def _digest(file):
    file.seek(0)
    h = hashlib.sha256()
    for chunk in iter(lambda: file.read(_BLOCK), b""):
        h.update(chunk)
    return h.hexdigest()


def _matches(path, digest, size):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
        with os.fdopen(fd, "rb") as file:
            s = os.fstat(fd)
            return stat.S_ISREG(s.st_mode) and s.st_size == size and _digest(file) == digest
    except OSError:
        return False


def _unchanged(db, folder, uid, stamp):
    row = db.execute("SELECT stamp, filename, bytes, mtime, checked FROM rm_pdf_exports "
                     "WHERE uid=? ORDER BY checked DESC LIMIT 1", (uid,)).fetchone()
    if not row or row[0] != stamp:
        return False
    _, filename, size, mtime, checked = row
    if not stamp and not 0 <= time.time() - checked < _UNKNOWN_REVISION_INTERVAL:
        return False
    if Path(filename).name != filename:
        return False
    try:
        s = (folder / filename).lstat()
        return stat.S_ISREG(s.st_mode) and s.st_size == size and s.st_mtime_ns == mtime
    except OSError:
        return False


def _save(conn, db, folder, uid, title, stamp):
    available = min(_MAX_EXPORT, shutil.disk_usage(folder).free - 32 * 1024 * 1024)
    if available <= 0:
        raise _ExportError("EXPORT_SPACE")
    with tempfile.NamedTemporaryFile(dir=folder, prefix=".rm2-", suffix=".part") as out:
        exporter = getattr(conn, "export_pdf", None)
        code = exporter(uid, out) if callable(exporter) else _stream(conn, uid, out, available)
        if code != 200:
            raise _ExportError("EXPORT_HTTP_%s" % code)
        size = out.seek(0, os.SEEK_END)
        out.seek(0)
        if size > available or not out.read(5) == b"%PDF-":
            raise _ExportError("EXPORT_FORMAT")
        out.seek(max(0, size - 4096))
        if not out.read().rstrip(b"\0\r\n\t ").endswith(b"%%EOF"):
            raise _ExportError("EXPORT_INCOMPLETE")
        digest = _digest(out)
        prior = db.execute("SELECT filename FROM rm_pdf_exports WHERE uid=? AND digest=?",
                           (uid, digest)).fetchone()
        exists = bool(prior and Path(prior[0]).name == prior[0] and
                      _matches(folder / prior[0], digest, size))
        if exists:
            dest = folder / prior[0]
        else:
            os.fsync(out.fileno())
            timestamp = datetime.datetime.now().strftime("%Y-%m-%d %H.%M.%S")
            base = "%s — %s [%s]" % (title, timestamp, digest[:8])
            for index in range(1000):
                suffix = "" if not index else " (%d)" % (index + 1)
                dest = folder / (base + suffix + ".pdf")
                try:
                    # Publish the fully written file atomically. Never overwrite.
                    os.link(out.name, dest)
                    break
                except FileExistsError:
                    # A distinct tablet document may have the same title and bytes.
                    # Only the per-ID digest ledger establishes local ownership.
                    continue
            else:
                raise _ExportError("EXPORT_CONFLICT")
        with db:
            db.execute("INSERT OR REPLACE INTO rm_pdf_exports "
                       "(uid,digest,stamp,filename,bytes,mtime,checked) VALUES(?,?,?,?,?,?,?)",
                       (uid, digest, stamp, dest.name, size, dest.lstat().st_mtime_ns, time.time()))
    return None if exists else dest.name


def pull(conn, db, folder: Path, explicit=False, notify=lambda code, text, reason=None: None, extra_ids=None):
    """Export saved PDFs. Auto uses only this uploader's verified delivery IDs.

    A manual call renders only explicitly selected IDs or confirmed deliveries.
    """
    counts = {"saved": 0, "skipped": 0, "failed": 0}
    selected = explicit and extra_ids is not None
    if selected:
        ids = [extra_ids] if isinstance(extra_ids, str) else extra_ids
    else:
        ids = [r[0] for r in db.execute(
            "SELECT remote_id FROM deliveries WHERE outcome='done' AND remote_id IS NOT NULL")]
    requested = {uid for uid in ids if isinstance(uid, str) and _ID.fullmatch(uid)}
    if not requested:
        return counts
    folder = Path(folder)
    if folder.is_symlink() or folder.parent.is_symlink():
        raise ValueError("Unsafe export directory")
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    with db:
        db.execute("""CREATE TABLE IF NOT EXISTS rm_pdf_exports (
            uid TEXT NOT NULL, digest TEXT NOT NULL, stamp TEXT NOT NULL,
            filename TEXT NOT NULL, bytes INTEGER NOT NULL, mtime INTEGER NOT NULL,
            checked REAL NOT NULL, PRIMARY KEY(uid,digest))""")
    found = _locate(conn, requested, explicit, notify)
    missing = len(requested - found.keys())
    counts["skipped"] += missing
    if explicit and missing:
        notify("PULL_MISSING", str(missing))
    for index, (uid, (title, stamp)) in enumerate(found.items(), 1):
        if not explicit and _unchanged(db, folder, uid, stamp):
            counts["skipped"] += 1
            continue
        progress.begin(title,index,len(found),"render")
        notify("PULL_START", title)
        try:
            name = _save(conn, db, folder, uid, title, stamp)
        except (_ExportError, OSError, http.client.HTTPException) as exc:
            counts["failed"] += 1
            reason = str(exc) if isinstance(exc, _ExportError) else "EXPORT_IO"
            notify("PULL_FAILED", title, reason)
            continue
        if name is not None:
            counts["saved"] += 1
            notify("PULL_SAVED", name)
        else:
            counts["skipped"] += 1
            if explicit:
                notify("PULL_SKIPPED", title)
    return counts
