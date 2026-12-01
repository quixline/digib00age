"""
archive_io.py — CBZ/CBR archive I/O for the editor core.

Ported from CAPT's utils/archive_xml_loader.py + utils/xml_archive_unpacker.py
(see v2_investigation_report.md). CBR support reinstated v2.4 Item 5/11
(EDITOR_SPEC.md Section 3.1/3.2) — read-only at the archive level; a rebuild
always produces a `.cbz`, never a `.cbr` (RAR creation needs a paid WinRAR
install, deliberately never a digib00age dependency).
"""

import logging
import os
import posixpath
import shutil
import tempfile
import uuid
from collections import Counter
from pathlib import Path
from typing import Optional

from backend import archive_formats

logger = logging.getLogger(__name__)

IMAGE_EXTENSIONS = (".jpg", ".jpeg", ".png", ".gif", ".bmp", ".webp")
# Everything the reader serves as a page (routers/reader.py), which a rebuild
# must therefore not lose or reorder.
PAGE_EXTENSIONS = IMAGE_EXTENSIONS + (".tif", ".tiff")


def find_xml_in_archive(archive_path: str) -> list[str]:
    """Return the names of any .xml entries in the archive."""
    try:
        with archive_formats._opener(archive_path) as z:
            return [f for f in z.namelist() if f.lower().endswith(".xml")]
    except Exception as exc:
        logger.error("Error reading archive %s: %s", archive_path, exc)
        return []


def extract_xml_from_archive(archive_path: str, xml_filename: str) -> Optional[str]:
    """Return the decoded contents of one XML entry, or None on failure."""
    try:
        with archive_formats._opener(archive_path) as z:
            return z.read(xml_filename).decode("utf-8")
    except Exception as exc:
        logger.error(
            "Error extracting %s from %s: %s", xml_filename, archive_path, exc
        )
        return None


def get_archive_page_count(archive_path: str) -> int:
    """Count image entries in the archive (used to auto-populate PageCount)."""
    try:
        with archive_formats._opener(archive_path) as z:
            return sum(
                1 for f in z.namelist()
                if f.lower().endswith(IMAGE_EXTENSIONS)
                and not archive_formats.is_macos_junk_entry(f)
            )
    except Exception as exc:
        logger.error("Error counting pages in %s: %s", archive_path, exc)
        return 0


def read_xml_and_page_count(archive_path: str) -> tuple[Optional[str], int]:
    """Combines find_xml_in_archive + extract_xml_from_archive + get_archive_page_count
    into a single archive open (was 3 separate opens/central-directory parses for one
    Basic Editor popup load — same redundant-reopen pattern PERFORMANCE.md findings
    #4/#5/#6 already fixed elsewhere, applied here)."""
    try:
        with archive_formats._opener(archive_path) as z:
            names = z.namelist()
            xml_files = [f for f in names if f.lower().endswith(".xml")]
            xml_content = z.read(xml_files[0]).decode("utf-8") if xml_files else None
            page_count = sum(
                1 for f in names
                if f.lower().endswith(IMAGE_EXTENSIONS)
                and not archive_formats.is_macos_junk_entry(f)
            )
            return xml_content, page_count
    except Exception as exc:
        logger.error("Error reading archive %s: %s", archive_path, exc)
        return None, 0


def _extract_archive_or_raise(archive, extract_dir: str) -> None:
    """extractall(), turning a corrupt-entry failure (bad CRC, truncated RAR,
    etc.) into a message that actually says so — every editor rewrite
    (write_comicinfo_to_cbz, keep_single_xml) goes through this, and without
    it a bare BadZipFile just surfaces as a generic 'could not save/resolve'
    string with no hint that the archive itself is the problem."""
    try:
        archive.extractall(extract_dir)
    except archive_formats.BAD_ARCHIVE_EXCEPTIONS as exc:
        raise RuntimeError(
            f"Archive is corrupted and can't be rebuilt ({exc}). Try manually "
            "repacking the file's pages into a new .cbz to fix it."
        ) from exc


def _is_page(name: str) -> bool:
    return (
        name.lower().endswith(PAGE_EXTENSIONS)
        and not archive_formats.is_macos_junk_entry(name)
    )


def _flat_names(paths: list[str]) -> dict[str, str]:
    """
    The name each file takes at the root of a rebuilt archive, by its path
    within the extracted one (BUG-072).

    Pages keep their own names unless two would clash (ignoring case, for
    Windows) or the new names would put them in a different reading order.
    Then every page is numbered in its present order, which is the reader's:
    sorted by full path. Any other file that clashes gets a number after its
    name, and a file at the root keeps the plain one.
    """
    pages = sorted(p for p in paths if _is_page(p))
    names = [posixpath.basename(p) for p in pages]
    if len({n.casefold() for n in names}) < len(names) or sorted(names) != names:
        width = max(4, len(str(len(names))))
        names = [f"{i:0{width}d}_{n}" for i, n in enumerate(names, 1)]
    flat = dict(zip(pages, names))

    taken = {n.casefold() for n in names}
    others = (p for p in paths if p not in flat)
    for path in sorted(others, key=lambda p: (p.count("/"), p)):
        name = posixpath.basename(path)
        stem, suffix = os.path.splitext(name)
        number = 2
        while name.casefold() in taken:
            name = f"{stem}_{number}{suffix}"
            number += 1
        taken.add(name.casefold())
        flat[path] = name
    return flat


def flatten_and_zip(extract_dir: str, target_dir: str) -> str:
    """
    Flatten extract_dir (archive members may be nested; the rebuilt zip
    stores everything flat at the root, matching CAPT's existing behaviour)
    and zip it into a new staged archive inside target_dir. No file is
    overwritten by another of the same name, and pages stay in reading order
    (see _flat_names). Does **not**
    move/replace anything — purely builds the staged file and returns its
    path, so callers with different replace semantics (an in-place editor
    rewrite vs. Convert Images' stage/validate/backup flow, §11.3.4) can
    share this step without also sharing what happens after it.

    Staged in target_dir (normally the same directory as the eventual
    destination), not the OS temp directory — a later `os.replace` is only
    atomic within a single filesystem, and the library commonly lives on a
    different drive than the OS temp dir.
    """
    flat_dir = tempfile.mkdtemp(prefix="cv_flatten_")
    try:
        sources = {}
        for root, _dirs, files in os.walk(extract_dir):
            for name in files:
                source = os.path.join(root, name)
                path = Path(os.path.relpath(source, extract_dir)).as_posix()
                # Drop macOS AppleDouble sidecars and __MACOSX/ contents
                # (BUGS.md BUG-028) — never real page content, don't let a
                # rebuild carry them forward.
                if archive_formats.is_macos_junk_entry(path):
                    continue
                sources[path] = source

        for path, name in _flat_names(list(sources)).items():
            shutil.copy2(sources[path], os.path.join(flat_dir, name))

        staging_base = os.path.join(target_dir, f".cv_tmp_{uuid.uuid4().hex}")
        return shutil.make_archive(staging_base, "zip", flat_dir)
    finally:
        shutil.rmtree(flat_dir, ignore_errors=True)


def _page_contents(archive_path: str) -> list[tuple[Optional[int], int]]:
    """Checksum and unpacked size of every page, from the archive's file list.
    The checksum is None where a RAR doesn't record one. A page listed twice
    under one name with the same contents is one page."""
    with archive_formats._opener(archive_path) as archive:
        pages = dict.fromkeys(
            (info.filename, info.CRC, info.file_size)
            for info in archive.infolist()
            if not info.is_dir() and _is_page(info.filename)
        )
    return [(crc, size) for _name, crc, size in pages]


def _count_lost_pages(original: str, rebuilt: str) -> int:
    """How many of the original's pages aren't in the rebuilt archive."""
    before, after = _page_contents(original), _page_contents(rebuilt)
    if any(crc is None for crc, _size in before):
        before = [(None, size) for _crc, size in before]
        after = [(None, size) for _crc, size in after]
    return sum((Counter(before) - Counter(after)).values())


def _rebuild_archive(extract_dir: str, archive_path: str) -> str:
    """
    Shared final stage of every editor archive rewrite (EDITOR_SPEC.md
    Section 3.2): flatten + zip (see flatten_and_zip), then replace the
    original file with it.

    **CBR source → CBZ output (EDITOR_SPEC.md Section 3.2, v2.4 Item 5/11).**
    The rebuild always produces a zip archive — when `archive_path` is a
    `.cbr`, the rebuilt zip is written to a sibling `.cbz` path instead of
    overwriting the `.cbr` in place, and the original `.cbr` is deleted only
    once the new `.cbz` is confirmed written. Returns the final path
    (unchanged for a `.cbz` source, the new sibling path for a `.cbr` one) —
    callers whose archive is tracked elsewhere (a DB row, a working-set dict)
    must update that tracking to the returned path.

    Before the original is touched, every one of its pages is checked to be in
    the rebuilt archive (BUG-072): a page can be lost while unpacking too, as
    when two names differ only in case on Windows.

    :raises FileExistsError: source is `.cbr` and a sibling `.cbz` already
        exists — no silent clobber, same guard principle used elsewhere.
    :raises RuntimeError: a page is missing from the rebuilt archive.
    """
    is_cbr = archive_path.lower().endswith(".cbr")
    final_path = str(Path(archive_path).with_suffix(".cbz")) if is_cbr else archive_path

    if is_cbr and os.path.exists(final_path):
        raise FileExistsError(f"{final_path} already exists")

    staged_zip = flatten_and_zip(extract_dir, os.path.dirname(final_path))
    try:
        lost = _count_lost_pages(archive_path, staged_zip)
        if lost:
            raise RuntimeError(
                f"Rebuilding would lose {lost} page(s) from this archive, so "
                "nothing was changed. Files inside it have names that clash; "
                "repack its pages into a new .cbz with different names."
            )
        os.replace(staged_zip, final_path)
    except Exception:
        # final_path is untouched on a failed check or replace — only
        # staged_zip would otherwise be orphaned in the library folder.
        try:
            os.remove(staged_zip)
        except OSError:
            pass
        raise

    if is_cbr:
        os.remove(archive_path)

    return final_path


def write_comicinfo_to_cbz(archive_path: str, xml_content: str) -> str:
    """
    Write ComicInfo.xml into an archive via full archive rebuild — extract,
    overwrite ComicInfo.xml, rebuild (see _rebuild_archive). No in-place
    patching. Every earlier ComicInfo.xml, at any depth and in any case, is
    removed first: one in a folder would otherwise replace the new one when
    the archive is flattened (BUG-072).

    Returns the final archive path (see _rebuild_archive's CBR→CBZ note).

    :raises: on any I/O failure — callers are expected to handle/report it.
    """
    extract_dir = tempfile.mkdtemp(prefix="cv_editor_unpack_")
    try:
        with archive_formats._opener(archive_path) as archive:
            _extract_archive_or_raise(archive, extract_dir)

        for root, _dirs, files in os.walk(extract_dir):
            for name in files:
                if name.casefold() == "comicinfo.xml":
                    os.remove(os.path.join(root, name))

        with open(
            os.path.join(extract_dir, "ComicInfo.xml"), "w", encoding="utf-8"
        ) as f:
            f.write(xml_content)

        return _rebuild_archive(extract_dir, archive_path)
    finally:
        shutil.rmtree(extract_dir, ignore_errors=True)


def keep_single_xml(archive_path: str, keep_filename: str) -> str:
    """
    Resolve a multi-ComicInfo.xml archive (EDITOR_SPEC.md Section 3.5, Full
    Editor only): delete every *.xml entry, in any folder, except
    keep_filename, move it to ComicInfo.xml at the root, then rebuild.

    Returns the final archive path (see _rebuild_archive's CBR→CBZ note).

    :raises: on any I/O failure, or if keep_filename isn't actually in the
        archive.
    """
    extract_dir = tempfile.mkdtemp(prefix="cv_editor_unpack_")
    try:
        with archive_formats._opener(archive_path) as archive:
            _extract_archive_or_raise(archive, extract_dir)

        keep_path = os.path.normpath(os.path.join(extract_dir, keep_filename))
        if not os.path.isfile(keep_path):
            raise FileNotFoundError(f"{keep_filename} not found in archive")

        for root, _dirs, files in os.walk(extract_dir):
            for name in files:
                candidate = os.path.normpath(os.path.join(root, name))
                if (
                    name.lower().endswith(".xml")
                    and os.path.normcase(candidate) != os.path.normcase(keep_path)
                ):
                    os.remove(candidate)

        target_path = os.path.normpath(os.path.join(extract_dir, "ComicInfo.xml"))
        if os.path.normcase(keep_path) != os.path.normcase(target_path):
            shutil.move(keep_path, target_path)

        return _rebuild_archive(extract_dir, archive_path)
    finally:
        shutil.rmtree(extract_dir, ignore_errors=True)
