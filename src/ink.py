"""Copy only explicitly selected native PDF exports to KOReader books/Annotated.

Render one file at a time. Close the native SSH tunnel before opening the book
transfer session and keep all transient export state outside the Mac library.
"""
from contextlib import closing
from pathlib import Path
import ipaddress
import os
import re
import sqlite3
import tempfile
import unicodedata

import bridge_core as bridge
import handoff
import progress
import return_pdf


_ID = re.compile(r'(?:[a-fA-F0-9]{8}(?:-[a-fA-F0-9]{4}){3}-[a-fA-F0-9]{12}|[a-fA-F0-9]{32})')
_LAN = tuple(map(ipaddress.IPv4Network, ('192.168.0.0/16', '10.0.0.0/8', '172.16.0.0/12')))
_ITEM_ERRORS = {'INK_MISSING', 'INK_EXPORT', 'KO_NAME', 'KO_FILE', 'KO_IO'}


def _render(addr, password, uid, root, result, ordinal=(1, 1)):
    folder = root / 'Exports'

    def notice(code, text, reason=None):
        if code == 'PULL_START':
            result['title'] = text
            progress.begin(text, *ordinal, stage='render')

    with closing(sqlite3.connect(':memory:')) as db:
        with handoff.auth_env(password) as env:
            tunnel = bridge.Connection(addr, env)
            try:
                with tunnel.open() as conn:
                    conn.check(16)
                    counts = return_pdf.pull(conn, db, folder, explicit=True,
                                             notify=notice, extra_ids=[uid])
            except bridge.Stop:
                for tag in ('HOST_KEY', 'LAN_ACCESS', 'AUTH', 'OFFLINE'):
                    if tag in tunnel.errors:
                        raise bridge.Stop(tag) from None
                if not tunnel.logged_in and 'REFUSED' in tunnel.errors:
                    raise bridge.Stop('SSH_REFUSED') from None
                raise
            except return_pdf._ExportError:
                raise bridge.Stop('IMPORT_HTTP_UNAVAILABLE') from None
        if counts['saved'] != 1:
            raise bridge.Stop('INK_EXPORT' if counts['failed'] else 'INK_MISSING')
        digest, filename = db.execute(
            'SELECT digest, filename FROM rm_pdf_exports WHERE uid=?', (uid,)
        ).fetchone()
    # The exporter's title is already a sanitized, bounded basename. Use its
    # content digest instead of a timestamp so identical bytes deduplicate.
    title = unicodedata.normalize('NFC', result['title'])
    dest = root / f'{title} — 批注版 [{digest[:8]}].pdf'
    os.link(folder / filename, dest)
    return dest


def copy_selected(addr, password, ids):
    """Return one outcome per selected ID. No paper tablet metadata is changed."""
    try:
        ip = ipaddress.IPv4Address(addr)
    except ipaddress.AddressValueError:
        raise bridge.Stop('WIFI_IP_INVALID') from None
    if not any(ip in net for net in _LAN) or str(ip).startswith('10.11.99.'):
        raise bridge.Stop('WIFI_IP_INVALID')
    if not password:
        raise bridge.Stop('NO_PASSWORD')
    if (not isinstance(ids, (tuple, list)) or not 1 <= len(ids) <= 100
            or not all(isinstance(uid, str) and _ID.fullmatch(uid) for uid in ids)):
        raise bridge.Stop('BAD_SELECTION')
    import books

    results = []
    halted = None
    unique = dict.fromkeys(ids)
    for index, uid in enumerate(unique, 1):
        current = {'id': uid, 'title': uid, 'status': 'failed'}
        if halted:
            current['error'] = halted
        else:
            try:
                with tempfile.TemporaryDirectory(prefix='pb-ink-') as tmp:
                    pdf = _render(str(ip), password, uid, Path(tmp), current, (index, len(unique)))
                    current['title'] = pdf.name
                    current['status'] = books.send(str(ip), password, pdf, subdir='Annotated')
            except bridge.Stop as exc:
                tag = str(exc)
                if tag not in _ITEM_ERRORS:
                    if not results:
                        raise
                    # A lost connection should not restart an already sent batch.
                    halted = tag
                current['error'] = tag
            except (OSError, sqlite3.Error):
                current['error'] = 'LOCAL_IO'
        results.append(current)
    return results
