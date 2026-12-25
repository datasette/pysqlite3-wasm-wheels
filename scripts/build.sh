#!/usr/bin/env bash
# Build a pysqlite3 Pyodide wheel against one tagged version of SQLite.
#
#   scripts/build.sh 3.54.1
#
# The SQLite source comes from the matching "version-X.Y.Z" tag of the GitHub
# mirror. The finished wheel is written to wheels/.
#
# Requires: uv, git, make, a C compiler and tclsh (older SQLite releases need
# tclsh to generate the amalgamation).
set -euo pipefail

SQLITE_VERSION="${1:?usage: build.sh SQLITE_VERSION}"
SQLITE_REPO="${SQLITE_REPO:-https://github.com/sqlite/sqlite.git}"
PYODIDE_VERSION="${PYODIDE_VERSION:-314.0.8}"   # must match the Pyodide that loads the wheel
PYTHON_VERSION="${PYTHON_VERSION:-3.14}"        # must match that Pyodide's Python
PYSQLITE3_VERSION="${PYSQLITE3_VERSION:-0.6.2}"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD_DIR:-$ROOT/build}"
mkdir -p "$BUILD"
cd "$BUILD"

# 1. Build tools, shared by every build
if [ ! -x venv/bin/pyodide ]; then
  uv venv --python "$PYTHON_VERSION" venv
  uv pip install --python venv/bin/python pyodide-build pip
fi
# shellcheck disable=SC1091
source venv/bin/activate
if [ ! -f ".xbuildenv-$PYODIDE_VERSION" ]; then
  pyodide xbuildenv install "$PYODIDE_VERSION"
  pyodide xbuildenv install-emscripten
  touch ".xbuildenv-$PYODIDE_VERSION"
fi

# 2. SQLite amalgamation, generated from the tagged source with the native
#    compiler (so this has to happen before the Emscripten environment is loaded)
SRC="$BUILD/sqlite-$SQLITE_VERSION"
for attempt in 1 2 3 4 5; do
  rm -rf "$SRC"
  git -c advice.detachedHead=false clone --quiet --depth 1 \
    --branch "version-$SQLITE_VERSION" "$SQLITE_REPO" "$SRC" && break
  # Exit code 3 tells build_missing.py this was the network, not the build
  [ "$attempt" = 5 ] && exit 3
  sleep $((attempt * 5))
done
mkdir "$SRC/bld"
(
  cd "$SRC/bld"
  ../configure >configure.log 2>&1 || { tail -n 40 configure.log; exit 1; }
  # Both Lemon and mkkeywordhash need the syntax flags.
  parser_flags="$(python "$ROOT/scripts/build_flags.py" "$SRC")"
  make sqlite3.c OPTS="$parser_flags" >make.log 2>&1 || { tail -n 40 make.log; exit 1; }
)

# 3. pysqlite3, with the amalgamation dropped into its root. setup.py compiles
#    sqlite3.c into the extension when it finds it there
if [ ! -f "pysqlite3-$PYSQLITE3_VERSION.tar.gz" ]; then
  pip download "pysqlite3==$PYSQLITE3_VERSION" --no-deps --no-binary :all:
fi
PKG="$BUILD/pysqlite3-$PYSQLITE3_VERSION-sqlite-$SQLITE_VERSION"
rm -rf "$PKG"
mkdir "$PKG"
tar xzf "pysqlite3-$PYSQLITE3_VERSION.tar.gz" -C "$PKG" --strip-components 1
cp "$SRC/bld/sqlite3.c" "$SRC/bld/sqlite3.h" "$PKG/"

# 4. Build. No mmap in WASM. -fvisibility=hidden stops the wheel's SQLite
#    symbols resolving against the SQLite that is statically linked into Pyodide
cd "$PKG"
# Manage UPDATE_DELETE_LIMIT here so setup.py cannot enable it independently.
grep -vE 'SQLITE_MAX_MMAP_SIZE|SQLITE_ENABLE_UPDATE_DELETE_LIMIT' setup.py >setup.py.new
mv setup.py.new setup.py
flags="$(python "$ROOT/scripts/build_flags.py" "$SRC" --output pysqlite3/build_flags.json)"
echo "SQLite $SQLITE_VERSION flags: $flags"
# Keep the exact selection with the wheel so the index can be rebuilt offline.
echo 'include pysqlite3/build_flags.json' >> MANIFEST.in
# shellcheck disable=SC1091
source "$(pyodide config get emsdk_dir)/emsdk_env.sh" >/dev/null 2>&1
CFLAGS="-fvisibility=hidden -DSQLITE_THREADSAFE=0 $flags" pyodide build .

# 5. Every build produces the same filename, so put the SQLite version in the
#    wheel filename's optional build tag slot, straight after the pysqlite3
#    version: pysqlite3-0.6.2-3.54.1-cp314-cp314-pyemscripten_2026_0_wasm32.whl
#    The rest of the name is the Python / Pyodide ABI the wheel is compatible with.
WHEELS_DIR="${WHEELS_DIR:-$ROOT/wheels}"
mkdir -p "$WHEELS_DIR"
for whl in dist/*.whl; do
  name="$(basename "$whl")"
  prefix="pysqlite3-$PYSQLITE3_VERSION-"
  out="$WHEELS_DIR/${prefix}${SQLITE_VERSION}-${name#"$prefix"}"
  cp "$whl" "$out"
  echo "Built $out"
done
