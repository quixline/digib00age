"""
page_fingerprint.py — what identifies a comic by its pages (v2.8 Item 4): the
server's half of matching a file on a device to an issue.

This must give exactly the app's value (flutter_app/lib/services/
local_cbz_service.dart, `fingerprint`, with zip_reader.dart for how names are
read). The rules here are therefore the app's, not the reader's: which entries
are pages, how a name is decoded and how names are ordered all differ from the
rest of the server. Both sides are tested against the same sample archives.

SHA-256 over, per page in order, 4 bytes of CRC-32 and 8 of unpacked size,
little-endian. Taken from the zip's file list, so nothing is unpacked.
"""
from __future__ import annotations

import errno
import hashlib
import posixpath
import struct
import zipfile
from typing import Optional

import rarfile

from backend import archive_formats

_PAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".gif", ".webp", ".bmp"}
# The start of both RAR signatures; what follows tells RAR4 from RAR5.
_RAR_SIGNATURE = b"Rar!\x1a\x07"
_UTF8_FLAG = 0x800


def _name(info: zipfile.ZipInfo) -> str:
    """The entry's name as the app reads it: its raw bytes as UTF-8, whatever
    the archive says they are, with forward slashes."""
    # orig_filename is the name as stored; filename may have been cut short or
    # replaced.
    encoding = "utf-8" if info.flag_bits & _UTF8_FLAG else "cp437"
    raw = info.orig_filename.encode(encoding)
    return raw.decode("utf-8-sig", errors="replace").replace("\\", "/")


def _is_page(name: str) -> bool:
    if name.endswith("/"):
        return False
    if (posixpath.basename(name).startswith(".")
            or name.startswith("__MACOSX/") or "/__MACOSX/" in name):
        return False
    return posixpath.splitext(name)[1].lower() in _PAGE_EXTENSIONS


def _digest(pages: dict) -> str:
    """SHA-256 over each page's CRC-32 and size, `pages` being name -> (CRC,
    size). "" if there are none."""
    if not pages:
        return ""
    digest = hashlib.sha256()
    # The app orders names by their UTF-16 code units.
    for name in sorted(pages, key=lambda n: n.encode("utf-16-be", "surrogatepass")):
        crc, size = pages[name]
        digest.update(struct.pack("<IQ", crc, size))
    return digest.hexdigest()


def _from_zip(file) -> str:
    with zipfile.ZipFile(file) as archive:
        # A repeated name keeps the last entry.
        pages = {}
        for info in archive.infolist():
            name = _name(info)
            if _is_page(name):
                pages[name] = (info.CRC, info.file_size)
    return _digest(pages)


def _from_rar(file) -> str:
    """The same from a RAR's list of files (v2.9 Item 3), read with rarfile and
    never unpacked. "" where the app can't make one either, for the three
    reasons SPEC.md §19 lists: a password, one part of a set, a page with no
    CRC-32 (RAR5 made with BLAKE2).

    The server differs from the app in two ways, on purpose: it reads only the
    list, so a solid RAR4 (which the app can't unpack) still gets one, and a
    file cut off inside its data lists the pages its headers list."""
    # part_only: this file alone, never the other files of a set.
    with rarfile.RarFile(file, part_only=True) as archive:
        if archive.needs_password():
            return ""
        split = rarfile.RAR_FILE_SPLIT_BEFORE | rarfile.RAR_FILE_SPLIT_AFTER
        pages = {}
        for info in archive.infolist():
            if info.flags & split:
                return ""
            if info.is_dir() or info.is_symlink():
                continue
            name = info.filename.replace("\\", "/")
            if not _is_page(name):
                continue
            if info.CRC is None:
                return ""
            # A repeated name keeps the last entry.
            pages[name] = (info.CRC, info.file_size)
    return _digest(pages)


def _fingerprint_of(file) -> str:
    # By the file's own bytes, not its name, as the app does.
    head = file.read(len(_RAR_SIGNATURE))
    file.seek(0)
    if head == _RAR_SIGNATURE:
        return _from_rar(file)
    return _from_zip(file)


def page_fingerprint(path: str) -> Optional[str]:
    """The fingerprint of the CBZ or CBR at `path`. "" if it isn't a readable
    archive or has no pages, which nothing matches. None if it can't be opened
    just now, so that it is tried again. Never raises."""
    try:
        file = archive_formats.retry_on_windows_replace_race(lambda: open(path, "rb"))
    except OSError:
        return None
    with file:
        try:
            return _fingerprint_of(file)
        except OSError as exc:
            # EINVAL is a seek to nowhere: the archive's own offsets are wrong.
            return "" if exc.errno == errno.EINVAL else None
        except Exception:
            return ""
