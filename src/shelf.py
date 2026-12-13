"""Selected original PDFs/EPUBs from the native web API to KOReader.

Only GET requests via a pinned SSH tunnel. The downloaded rmdoc ZIP and book
are ephemeral private files on the Mac. No access to xochitl's backing store.
"""
import contextlib
import http.client
import os
from pathlib import Path
import re
import shutil
import stat
import tempfile
import unicodedata
import zipfile
import zlib
from collections import deque

import books
import progress
import bridge_core as b
import handoff
import return_pdf

_UUID = re.compile(r'(?:[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}|[a-f0-9]{32})', re.I)
_BOOK = re.compile(r'(' + _UUID.pattern + r')\.(pdf|epub)', re.I)
_LIMIT = 1024 * 1024 * 1024
_RESERVE = 64 * 1024 * 1024
_BLOCK = 256 * 1024


class _Problem(Exception):
    """Only short error codes for the GUI. Never include response data."""


@contextlib.contextmanager
def _session(addr, password):
    # Validate the LAN-only address before creating the existing USB alias tunnel.
    books._command(addr, '')
    if not password:
        raise b.Stop('NO_PASSWORD')
    with handoff.auth_env(password) as env:
        conn = b.Connection(str(addr), env)
        try:
            with conn.open() as c:
                c.check(16)
                yield c
        except b.Stop:
            for tag in ('HOST_KEY', 'LAN_ACCESS', 'AUTH', 'OFFLINE'):
                if tag in conn.errors:
                    raise b.Stop(tag)
            if not conn.logged_in and 'REFUSED' in conn.errors:
                raise b.Stop('SSH_REFUSED')
            raise


def _component(title, uid):
    title = ''.join(ch if ch.isprintable() and ch not in '/\\:*?"<>|' else '_' for ch in title)
    title = title.strip(' .') or 'Untitled-' + uid[:8]
    # Leave room for collision suffixes and decomposed filenames on APFS.
    title = unicodedata.normalize('NFD', title).encode()[:170].decode('utf-8', 'ignore')
    return unicodedata.normalize('NFC', title.rstrip(' .'))


def _index(c):
    queue, visited = deque([('', '')]), set()
    rows = {}
    try:
        while queue:
            folder, prefix = queue.popleft()
            if folder in visited:
                continue
            if len(visited) >= 256:
                raise b.Stop('LIST_TOO_LARGE')
            visited.add(folder)
            for uid, (name, kind, fmt) in c.docs(folder).items():
                if not _UUID.fullmatch(uid) or uid in getattr(c, 'deleted_ids', ()):
                    continue
                title = _component(c.display_names.get(uid, name), uid)
                if 'collection' in kind or kind == 'folder':
                    if title.casefold() not in ('trash', '废纸篓', '回收站'):
                        queue.append((uid, prefix + title + '/'))
                    continue
                if kind not in ('documenttype', 'document', 'pdf', 'epub', ''):
                    continue
                if fmt in ('epub', 'application/epub+zip'):
                    hint = 'epub'
                elif fmt in ('pdf', 'application/pdf'):
                    hint = 'pdf'
                elif fmt in ('', 'none'):
                    hint = ''
                else:
                    continue
                stem = re.sub(r'\.(?:pdf|epub)$', '', title, flags=re.I).strip(' .') or uid[:8]
                rows[uid] = (prefix, stem, hint)
                if len(rows) > 20000:
                    raise b.Stop('LIST_TOO_LARGE')
    finally:
        if len(visited) > 1:
            c.docs('')  # the USB web UI uses its last directory for imports

    # Destination is flat. Use deterministic, ID-based suffixes for collisions
    # regardless of which subset the user selects on any particular run.
    used, result = set(), {}
    for uid in sorted(rows):
        folder, stem, hint = rows[uid]
        basename = stem
        counter = 0
        while basename.casefold() in used:
            counter += 1
            suffix = uid[:8] + ('-' + str(counter) if counter > 1 else '')
            basename = stem + ' (' + suffix + ')'
        used.add(basename.casefold())
        result[uid] = (folder + basename + '.' + (hint or 'pdf'), basename, hint)
    return result


def catalog(addr, password):
    with _session(addr, password) as c:
        rows = _index(c)
    return sorted(({'id': uid, 'title': row[0]} for uid, row in rows.items()),
                  key=lambda item: item['title'].casefold())


def _capacity(folder):
    return min(_LIMIT, shutil.disk_usage(folder).free - _RESERVE)


def _stream(src, dst, expected, available, stage='download'):
    if available <= 0 or (expected is not None and expected > available):
        raise _Problem('space')
    while True:
        chunk = src.read(_BLOCK)
        if not chunk:
            break
        if dst.tell() + len(chunk) > available:
            raise _Problem('space')
        dst.write(chunk)
        progress.report(stage, dst.tell(), expected)
    if not dst.tell() or (expected is not None and expected != dst.tell()):
        raise _Problem('incomplete')


def _download(c, uid, directory, out):
    c.check()
    client = return_pdf._HTTP(c.sock)
    try:
        client.request('GET', '/download/' + uid + '/rmdoc',
                       headers={'Accept': '*/*', 'Connection': 'close', 'Referer': 'http://' + b.USB + '/'})
        r = client.getresponse()
        if r.status != 200:
            raise _Problem('missing' if r.status == 404 else 'http')
        _stream(r, out, r.length, _capacity(directory))
        out.seek(0)
        if out.read(4) != b'PK\x03\x04':
            raise _Problem('archive')
        out.seek(0)
    finally:
        client.close()


def _pick(bundle, uid, hint):
    # Only inspect a UUID-named PDF or EPUB at archive root. Never extractall.
    # Some exports assign a fresh UUID; permit one unambiguous replacement.
    candidates = {}
    for member in bundle.infolist():
        match = _BOOK.fullmatch(member.orig_filename)
        if not match:
            continue
        if (member.flag_bits & 1 or member.file_size <= 0 or
                stat.S_IFMT(member.external_attr >> 16) not in (0, stat.S_IFREG)):
            raise _Problem('archive')
        identity, fmt = (s.lower() for s in match.groups())
        pair = candidates.setdefault(identity, {})
        if fmt in pair:
            raise _Problem('archive')
        pair[fmt] = member
    if uid.lower() in candidates:
        chosen = candidates[uid.lower()]
    elif len(candidates) == 1:
        chosen = next(iter(candidates.values()))
    else:
        raise _Problem('archive' if candidates else 'missing')
    fmt = hint or ('epub' if 'epub' in chosen else 'pdf')
    if fmt not in chosen:
        raise _Problem('missing')
    return fmt, chosen[fmt]


def _validate(path, fmt):
    if fmt == 'pdf':
        with path.open('rb') as stream:
            if b'%PDF-' not in stream.read(1024):
                raise _Problem('format')
            stream.seek(max(0, path.stat().st_size - 4096))
            if b'%%EOF' not in stream.read():
                raise _Problem('incomplete')
    else:
        with zipfile.ZipFile(path) as epub:
            if 'mimetype' in epub.namelist():
                mime = epub.getinfo('mimetype')
                if mime.file_size > 64 or epub.read(mime).strip() != b'application/epub+zip':
                    raise _Problem('format')
            elif 'META-INF/container.xml' not in epub.namelist():
                raise _Problem('format')


def _copy(c, addr, password, uid, stem, hint):
    with tempfile.TemporaryDirectory(prefix='paperbridge-shelf-') as folder:
        with tempfile.TemporaryFile(dir=folder) as archive:
            _download(c, uid, folder, archive)
            with zipfile.ZipFile(archive) as bundle:
                fmt, member = _pick(bundle, uid, hint)
                path = Path(folder) / (stem + '.' + fmt)
                if not books.valid_name(path.name):
                    raise _Problem('format')
                with bundle.open(member) as src, path.open('xb') as dst:
                    _stream(src, dst, member.file_size, _capacity(folder), 'extract')
        _validate(path, fmt)
        status = books.send(addr, password, path, subdir='My files')
        return status, path.name


def copy_selected(addr, password, ids):
    if (not isinstance(ids, (list, tuple)) or not 1 <= len(ids) <= 100 or
            not all(isinstance(uid, str) and _UUID.fullmatch(uid) for uid in ids)):
        raise b.Stop('BAD_SELECTION')
    result = []
    with _session(addr, password) as c:
        rows = _index(c)
        unique = dict.fromkeys(ids)
        for index, uid in enumerate(unique, 1):
            status, title, reason = 'failed', uid, 'missing'
            if uid in rows:
                title, stem, hint = rows[uid]
                progress.begin(stem, index, len(unique))
                try:
                    status, title = _copy(c, addr, password, uid, stem, hint)
                    reason = 'exists' if status == 'conflict' else ''
                except _Problem as e:
                    reason = str(e)
                except (zipfile.BadZipFile, zipfile.LargeZipFile, zlib.error, EOFError,
                        RuntimeError, NotImplementedError, ValueError):
                    reason = 'archive'
                except (OSError, http.client.HTTPException):
                    reason = 'io'
            result.append({'id': uid, 'title': title, 'status': status, 'reason': reason})
    return result
