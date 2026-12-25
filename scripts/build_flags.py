"""Select optional features from the SQLite sources used for this build."""

import argparse
import json
import re
from pathlib import Path

FLAGS = json.loads((Path(__file__).resolve().parent.parent / "build-flags.json").read_text())


def guarded_flags(source, prefix):
    """Find whole macro names in Lemon or C conditional directives."""
    directives = re.findall(rf"^\s*{prefix}\s*if\w*\b.*", source, re.MULTILINE)
    return set(re.findall(r"\bSQLITE_ENABLE_\w+\b", "\n".join(directives)))


def version_key(version):
    return tuple(map(int, version.strip().split(".")))


def select_flags(version, grammar, amalgamation=None):
    # Lemon decides which syntax exists before the C compiler ever sees it.
    parser = guarded_flags(grammar, "%")
    compiler = set()
    if amalgamation is not None:
        # ctime.c reports compile options, even for features missing from the build.
        implementation = re.sub(
            r"Begin file ctime\.c.*?End of ctime\.c", "", amalgamation, flags=re.DOTALL
        )
        compiler = guarded_flags(implementation, "#")
    return [
        flag
        for flag, info in FLAGS.items()
        if version_key(version) >= version_key(info.get("min_version", "0"))
        and flag in (parser if info.get("parser") else compiler)
    ]


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("src", type=Path, help="SQLite source directory")
    parser.add_argument("--output", type=Path, help="Record final flags in the package")
    args = parser.parse_args()
    version = (args.src / "VERSION").read_text()
    grammar = (args.src / "src/parse.y").read_text(encoding="latin-1")
    if args.output:
        source = (args.src / "bld/sqlite3.c").read_text(encoding="latin-1")
        flags = select_flags(version, grammar, source)
        args.output.write_text(json.dumps(flags) + "\n")
    else:
        flags = select_flags(version, grammar)
    print(" ".join("-D" + flag for flag in flags))
