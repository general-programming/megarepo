# /// script
# requires-python = ">=3.11"
# dependencies = ["pyyaml>=6"]
# ///
"""Syntax-check every VMRule in this app with vmalert -dryRun, then run the vmalert-tool unit tests.

Both tools read plain rule files, so spec.groups is extracted from the VMRule manifests into a
temporary directory on each run; test files name the real manifests in rule_files.
"""

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

import yaml

TESTS_DIR = Path(__file__).resolve().parent
APP_DIR = TESTS_DIR.parent


def extract_groups(manifest: Path) -> list[dict]:
    """Return the spec.groups of every VMRule document in a manifest, in file order."""
    groups: list[dict] = []
    for doc in yaml.safe_load_all(manifest.read_text()):
        if isinstance(doc, dict) and doc.get("kind") == "VMRule":
            groups.extend(doc["spec"]["groups"])
    return groups


def find_vmrules(app_dir: Path) -> list[Path]:
    """Return every manifest under app_dir, outside its tests/, that holds a VMRule."""
    tests = app_dir / "tests"
    return sorted(
        p
        for p in app_dir.rglob("*.yaml")
        if tests not in p.parents and extract_groups(p)
    )


def strip_annotations(groups: list[dict]) -> list[dict]:
    """Return a copy of groups whose rules carry no annotations."""
    return [
        {
            **g,
            "rules": [
                {k: v for k, v in r.items() if k != "annotations"} for r in g["rules"]
            ],
        }
        for g in groups
    ]


def write_rules(
    manifest: Path, app_dir: Path, out_dir: Path, annotations: bool = True
) -> Path:
    """Write a manifest's groups as a vmalert rule file, mirroring its path under app_dir."""
    groups = extract_groups(manifest)
    if not groups:
        sys.exit(f"{manifest}: no VMRule spec.groups to test")
    if not annotations:
        groups = strip_annotations(groups)
    out = out_dir / manifest.resolve().relative_to(app_dir.resolve())
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(yaml.safe_dump({"groups": groups}, sort_keys=False))
    return out


def render_test(test_file: Path, app_dir: Path, out_dir: Path) -> Path:
    """Copy a test file into out_dir with its rule_files swapped for extracted rule files."""
    test = yaml.safe_load(test_file.read_text())
    # vmalert-tool compares annotations exactly; -dryRun still parses their templates.
    rules = [
        write_rules(test_file.parent / rf, app_dir, out_dir, annotations=False)
        for rf in test["rule_files"]
    ]
    test["rule_files"] = [str(r) for r in rules]
    out = out_dir / test_file.name
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(yaml.safe_dump(test, sort_keys=False))
    return out


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--vmalert", default="vmalert", help="vmalert binary")
    parser.add_argument(
        "--vmalert-tool", default="vmalert-tool", help="vmalert-tool binary"
    )
    args = parser.parse_args()
    for tool in (args.vmalert, args.vmalert_tool):
        if shutil.which(tool) is None:
            sys.exit(
                f"{tool} not on PATH: get it from vmutils or nixpkgs#victoriametrics"
            )

    with tempfile.TemporaryDirectory() as tmp:
        rules = [
            write_rules(m, APP_DIR, Path(tmp, "dryrun")) for m in find_vmrules(APP_DIR)
        ]
        print(f"vmalert -dryRun: {len(rules)} VMRule manifests", flush=True)
        dry_run = subprocess.run(
            [
                args.vmalert,
                "-dryRun",
                "-loggerLevel=WARN",
                *[f"-rule={r}" for r in rules],
            ],
            check=False,
        )
        if dry_run.returncode != 0:
            return dry_run.returncode

        tests = [
            render_test(t, APP_DIR, Path(tmp, "unittest"))
            for t in sorted(TESTS_DIR.glob("*.test.yaml"))
        ]
        print(f"vmalert-tool unittest: {', '.join(t.name for t in tests)}", flush=True)
        unittest = [args.vmalert_tool, "unittest", *[f"--files={t}" for t in tests]]
        return subprocess.run(unittest, check=False).returncode


if __name__ == "__main__":
    sys.exit(main())
