#!/usr/bin/env python3
"""pi-packages-check.py - check that every pi package still points at the workspace.

The purpose is to catch a package that has quietly stopped being the artifact it
was. It is important because a local package path is resolved, not copied: pi
loads the directory the path names, so a path that survives a workspace
migration keeps loading a stale copy - and everything still works, which is
exactly why it goes unnoticed. On this box `pi-zulip` was loading from a May
backup for six months (2026-12-15): the extension loaded, the tools it
provided had changed, and nobody noticed until the extension was audited.

A local package that lives OUTSIDE the workspace is reported as a note: the
workspace sync cannot keep such a copy current, but whether it is drift or a
deliberate choice is the user's call. A local package whose path does not
exist at all is an issue - pi will fail to load it.

Output is one finding per line, in the format the workspace sync's finding
log uses:

    issue<TAB>pi<TAB>the reason
    note<TAB>pi<TAB>the reason

Usage:
    pi-packages-check.py [--settings PATH] [--workspace DIR]

Exit status:
    0  no issues (notes may still have been printed)
    1  at least one issue
    2  the check could not run (unreadable settings, no pi)
"""

from __future__ import annotations

import argparse
import json
import os
import sys

# A source with one of these prefixes is managed by pi or by a git remote, not
# by a path we can check.
SCHEMES = ("npm:", "git:", "http://", "https://", "file:", "github:")


def local_sources(packages):
    """Yield the package sources that are local paths."""
    for entry in packages:
        source = entry.get("source") if isinstance(entry, dict) else entry
        if not isinstance(source, str) or not source:
            continue
        if source.lower().startswith(SCHEMES):
            continue
        yield source


def check(settings_path: str, workspace: str | None):
    """Return a list of (kind, reason) findings."""
    findings = []
    try:
        with open(settings_path, encoding="utf-8") as handle:
            settings = json.load(handle)
    except FileNotFoundError:
        return []
    except (OSError, ValueError) as exc:
        return [("issue", f"cannot read the pi package list at {settings_path}: {exc}")]

    packages = settings.get("packages") or []
    base = os.path.dirname(os.path.abspath(settings_path))
    workspace_real = os.path.realpath(workspace) if workspace else None

    for source in local_sources(packages):
        resolved = os.path.realpath(os.path.join(base, source))
        if not os.path.exists(resolved):
            findings.append(
                ("issue", f"package path does not exist: {source} -> {resolved}")
            )
            continue
        if workspace_real and not (
            resolved == workspace_real or resolved.startswith(workspace_real + os.sep)
        ):
            findings.append(
                (
                    "note",
                    f"package resolves outside the workspace: {source} -> {resolved}"
                    " — the sync cannot keep it current; install it from the repo root",
                )
            )
    return findings


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(prog="pi-packages-check.py", description=__doc__)
    parser.add_argument("--settings", default=os.path.expanduser("~/.pi/agent/settings.json"))
    parser.add_argument("--workspace", default=None)
    args = parser.parse_args(argv)

    if not os.path.exists(args.settings):
        return 0  # pi is not installed here, or has no settings: nothing to check

    findings = check(args.settings, args.workspace)
    for kind, reason in findings:
        print(f"{kind}\tpi\t{reason}")

    return 1 if any(kind == "issue" for kind, _ in findings) else 0


if __name__ == "__main__":
    sys.exit(main())
