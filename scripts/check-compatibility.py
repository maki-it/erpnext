#!/usr/bin/env python3
"""Check that the pinned apps declare support for each other's pinned versions.

Reads [tool.bench.frappe-dependencies] from each app's pyproject.toml at its pinned tag.
"""

import json
import re
import sys
import time
import tomllib
import urllib.error
import urllib.request
from pathlib import Path

try:
    from packaging.specifiers import SpecifierSet
except ImportError:
    from pip._vendor.packaging.specifiers import SpecifierSet


def fetch_pyproject(repo: str, tag: str) -> dict:
    url = f"https://raw.githubusercontent.com/{repo}/{tag}/pyproject.toml"
    for attempt in range(5):
        try:
            with urllib.request.urlopen(url, timeout=30) as response:
                return tomllib.loads(response.read().decode())
        except urllib.error.URLError as error:
            # Retry outages, but not a missing file or tag
            if attempt == 4 or getattr(error, "code", 500) == 404:
                raise
            time.sleep(2**attempt)


def main() -> int:
    root = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
    pins = {"frappe": ("frappe/frappe", (root / "frappe-version.txt").read_text().strip())}
    for app in json.loads((root / "apps.json").read_text()):
        repo = re.sub(r"^https://github\.com/|\.git$", "", app["url"])
        pins[repo.split("/")[-1]] = (repo, app["branch"])

    errors = []
    for name, (repo, tag) in pins.items():
        if name == "frappe":
            continue
        try:
            bench = fetch_pyproject(repo, tag).get("tool", {}).get("bench", {})
        except urllib.error.URLError as error:
            errors.append(f"Could not read pyproject.toml of {name} {tag}: {error}")
            continue
        required = bench.get("frappe-dependencies", {})
        optional = bench.get("optional-frappe-dependencies", {})
        if "frappe" not in required:
            print(f"::warning::{name} {tag} does not declare a supported Frappe version")
        for dependency, spec in {**optional, **required}.items():
            if dependency not in pins:
                if dependency in required:
                    errors.append(f"{name} {tag} requires {dependency} {spec}, which is not installed")
                continue
            pinned = pins[dependency][1]
            supported = SpecifierSet(spec).contains(pinned.removeprefix("v"), prereleases=True)
            print(f"{'ok  ' if supported else 'FAIL'} {name} {tag} needs {dependency} {spec}, pinned: {pinned}")
            if not supported:
                errors.append(f"{name} {tag} needs {dependency} {spec}, but {pinned} is pinned")

    for error in errors:
        print(f"::error title=Incompatible versions::{error}")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
