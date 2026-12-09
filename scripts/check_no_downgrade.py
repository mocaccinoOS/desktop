#!/usr/bin/env python3
"""Fail if a package version moves backwards.

MocaccinoOS never downgrades a package. A version is a downgrade when the
*base* version (everything before the Mocaccino ``+N`` rebuild counter) sorts
lower than before, or when the base is unchanged but ``+N`` decreases.

Resets are allowed: dropping ``+N`` is fine as long as the underlying base
moved forward (a new upstream release or a new Gentoo ``-rN`` revision).

Examples
--------
Check the working tree against HEAD (the usual pre-commit check)::

    scripts/check_no_downgrade.py

Check an existing commit range::

    scripts/check_no_downgrade.py HEAD~1 HEAD

Check a branch against its merge base::

    scripts/check_no_downgrade.py origin/master HEAD

Exit status is 0 when no downgrade is found, 1 when one is found, and 2 on
usage or git errors.
"""

from __future__ import annotations

import argparse
import os
import re
import subprocess
import sys

# Gentoo version suffixes and their ordering relative to a plain release.
_SUFFIX_RANK = {"alpha": -4, "beta": -3, "pre": -2, "rc": -1, "p": 1}
_TOP_VERSION_RE = re.compile(r"^version:\s*(.+?)\s*$")
_COLLECTION_NAME_RE = re.compile(r"^    name:\s*\"?([^\"\s#]+)\"?\s*$")
_COLLECTION_VERSION_RE = re.compile(r"^    version:\s*(.+?)\s*$")
_COLLECTION_ENTRY_RE = re.compile(r"^  - ")
_CONSTRAINT_RE = re.compile(r"^[<>=!~]")

# Optional acceleration: portage's battle-tested vercmp when available.
_portage_vercmp = None
if os.environ.get("CHECK_NO_DOWNGRADE_NO_PORTAGE") != "1":
    try:  # pragma: no cover - depends on host packages
        from portage.versions import vercmp as _portage_vercmp  # type: ignore
    except Exception:
        _portage_vercmp = None


def split_mocaccino(version: str) -> tuple[str, int]:
    """Split ``<base>+<N>`` into the base version and the rebuild counter."""
    version = version.strip().strip('"').strip("'")
    match = re.match(r"^(.*)\+(\d+)$", version)
    if match:
        return match.group(1), int(match.group(2))
    return version, 0


def _split_gentoo_revision(version: str) -> tuple[str, int]:
    match = re.match(r"^(.*)-r(\d+)$", version)
    if match:
        return match.group(1), int(match.group(2))
    return version, 0


def _parse_suffix(token: str) -> tuple[int, int]:
    match = re.match(r"^(alpha|beta|pre|rc|p)(\d*)$", token)
    if match:
        return _SUFFIX_RANK[match.group(1)], int(match.group(2) or 0)
    # Unknown suffix: treat it like a plain release rather than crashing.
    return (0, 0)


def _parse_version(version: str):
    body, revision = _split_gentoo_revision(version)
    if "_" in body:
        main, suffix = body.split("_", 1)
        suffixes = [_parse_suffix(tok) for tok in suffix.split("_")]
    else:
        main, suffixes = body, []

    components = []
    for part in main.split("."):
        match = re.match(r"^(\d+)([a-z]?)$", part)
        if match:
            components.append((int(match.group(1)), match.group(2)))
        else:
            # Be permissive: unknown tokens still produce a total ordering.
            components.append((0, part))
    return components, suffixes, revision


def _compare_gentoo(left: str, right: str) -> int:
    """Return -1/0/1 if ``left`` is older/equal/newer than ``right``."""
    lcomp, lsuf, lrev = _parse_version(left)
    rcomp, rsuf, rrev = _parse_version(right)

    for index in range(max(len(lcomp), len(rcomp))):
        lval = lcomp[index] if index < len(lcomp) else (0, "")
        rval = rcomp[index] if index < len(rcomp) else (0, "")
        if lval != rval:
            return 1 if lval > rval else -1

    for index in range(max(len(lsuf), len(rsuf))):
        lval = lsuf[index] if index < len(lsuf) else (0, 0)
        rval = rsuf[index] if index < len(rsuf) else (0, 0)
        if lval != rval:
            return 1 if lval > rval else -1

    if lrev != rrev:
        return 1 if lrev > rrev else -1
    return 0


def compare_base(left: str, right: str) -> int:
    """Compare two base versions, preferring portage's vercmp when present."""
    if _portage_vercmp is not None:
        try:
            return _portage_vercmp(left, right)
        except Exception:
            pass
    return _compare_gentoo(left, right)


def downgrade_kind(old: str, new: str) -> str | None:
    """Return ``"base"``/``"revision"`` when ``new`` downgrades ``old``."""
    old_base, old_revision = split_mocaccino(old)
    new_base, new_revision = split_mocaccino(new)

    base_cmp = compare_base(new_base, old_base)
    if base_cmp < 0:
        return "base"
    if base_cmp == 0 and new_revision < old_revision:
        return "revision"
    return None


def _definition_versions(text: str) -> list[tuple[str | None, str]]:
    """Top-level package version(s) from a definition.yaml."""
    for line in text.splitlines():
        match = _TOP_VERSION_RE.match(line)
        if match:
            return [(None, match.group(1))]
    return []


def _collection_versions(text: str) -> list[tuple[str | None, str]]:
    """Version of each top-level entry in a collection.yaml.

    Only the entry's own ``name``/``version`` (4-space indent) is considered;
    nested requirements and emerge_packages use deeper indentation.
    """
    entries: list[tuple[str | None, str]] = []
    name: str | None = None
    versions: list[str] = []

    def flush() -> None:
        entries.extend((name, version) for version in versions)

    for line in text.splitlines():
        if _COLLECTION_ENTRY_RE.match(line):
            flush()
            name = None
            versions = []
            continue
        name_match = _COLLECTION_NAME_RE.match(line)
        if name_match:
            name = name_match.group(1)
            continue
        version_match = _COLLECTION_VERSION_RE.match(line)
        if version_match:
            version = version_match.group(1).strip()
            if not _CONSTRAINT_RE.match(version):
                versions.append(version)
    flush()
    return entries


def versions_for(path: str, text: str) -> list[tuple[str | None, str]]:
    if path.endswith("collection.yaml"):
        return _collection_versions(text)
    return _definition_versions(text)


def _git(*args: str) -> str:
    return subprocess.check_output(["git", *args], text=True)


def _changed_files(base_ref: str, target_ref: str | None) -> list[str]:
    args = ["diff", "--name-only", "--diff-filter=ACMR", base_ref]
    if target_ref:
        args.append(target_ref)
    paths = [line for line in _git(*args).splitlines() if line]
    return [
        path
        for path in paths
        if path.startswith("packages/")
        and (path.endswith("/definition.yaml") or path.endswith("/collection.yaml"))
    ]


def _read_at(ref: str, path: str) -> str | None:
    try:
        return _git("show", f"{ref}:{path}")
    except subprocess.CalledProcessError:
        return None  # Added file: no baseline to compare against.


def _read_target(ref: str | None, path: str) -> str | None:
    if ref is not None:
        return _read_at(ref, path)
    try:
        with open(path, encoding="utf-8") as handle:
            return handle.read()
    except FileNotFoundError:
        return None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(
        description="Fail when a package version moves backwards.",
    )
    parser.add_argument(
        "from_ref",
        nargs="?",
        default="HEAD",
        metavar="FROM",
        help="git revision to compare from (default: HEAD)",
    )
    parser.add_argument(
        "to_ref",
        nargs="?",
        default=None,
        metavar="TO",
        help="git revision to compare to (default: the working tree)",
    )
    parser.add_argument(
        "-q",
        "--quiet",
        action="store_true",
        help="only print problems and the summary",
    )
    args = parser.parse_args(argv)

    try:
        root = _git("rev-parse", "--show-toplevel").strip()
        os.chdir(root)
        paths = _changed_files(args.from_ref, args.to_ref)
    except subprocess.CalledProcessError as error:
        print(f"check_no_downgrade: git error: {error}", file=sys.stderr)
        return 2

    checked = 0
    downgrades: list[tuple[str, str | None, str, str, str]] = []
    target = args.to_ref or "working tree"

    for path in paths:
        old_text = _read_at(args.from_ref, path)
        new_text = _read_target(args.to_ref, path)
        if old_text is None or new_text is None:
            continue

        old_versions = versions_for(path, old_text)
        new_versions = versions_for(path, new_text)

        # Match collection entries by name, definition versions positionally.
        old_map: dict[str | None, str] = {}
        for index, (name, version) in enumerate(old_versions):
            old_map[name if name is not None else f"#{index}"] = version

        for index, (name, version) in enumerate(new_versions):
            key = name if name is not None else f"#{index}"
            if key not in old_map:
                continue
            old_version = old_map[key]
            checked += 1
            kind = downgrade_kind(old_version, version)
            label = name or "-"
            if kind:
                downgrades.append((path, name, old_version, version, kind))
            elif not args.quiet:
                print(f"  ok      {path} [{label}] {old_version} -> {version}")

    for path, name, old_version, version, kind in downgrades:
        label = f" [{name}]" if name else ""
        print(
            f"DOWNGRADE {path}{label} {old_version} -> {version} "
            f"({kind} moved backwards)",
            file=sys.stderr,
        )

    if downgrades:
        print(
            f"check_no_downgrade: {len(downgrades)} downgrade(s) found "
            f"between {args.from_ref} and {target}",
            file=sys.stderr,
        )
        return 1

    print(
        f"check_no_downgrade: checked {checked} version(s) between "
        f"{args.from_ref} and {target}: no downgrades"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
