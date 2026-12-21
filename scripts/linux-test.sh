#!/usr/bin/env bash
# Runs the MindAnkiCore test suite on Linux (CI / headless dev boxes).
#
# Why the custom SQLite: GRDB compiles its WAL-snapshot APIs whenever it links the
# *system* SQLite, assuming Apple's build (which enables SQLITE_ENABLE_SNAPSHOT).
# Distro libsqlite3 (e.g. Ubuntu) omits that flag, so linking fails. This script
# builds the matching amalgamation once with snapshots + FTS5 and links against it.
# On macOS just run `swift test` — none of this is needed.
#
# Requirements: Swift 6.0+ on PATH, gcc, curl, python3, libsqlite3-dev (headers).
set -euo pipefail

SQLITE_VERSION="${SQLITE_VERSION:-3450100}"   # 3.45.1
SQLITE_YEAR="${SQLITE_YEAR:-2024}"
CACHE_DIR="${MINDANKI_SQLITE_DIR:-$HOME/.cache/mindanki-sqlite/$SQLITE_VERSION}"
PKG_DIR="$(cd "$(dirname "$0")/../Packages/MindAnkiCore" && pwd)"

if [[ ! -f "$CACHE_DIR/libmindanki_sqlite3.so" ]]; then
    echo "→ Building SQLite $SQLITE_VERSION with SNAPSHOT + FTS5 into $CACHE_DIR"
    mkdir -p "$CACHE_DIR"
    tmp="$(mktemp -d)"
    curl -sSfL -o "$tmp/sqlite.zip" "https://www.sqlite.org/$SQLITE_YEAR/sqlite-amalgamation-$SQLITE_VERSION.zip"
    python3 -c "import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$tmp/sqlite.zip" "$tmp"
    gcc -O2 -fPIC -shared \
        -DSQLITE_ENABLE_SNAPSHOT -DSQLITE_ENABLE_FTS5 -DSQLITE_ENABLE_COLUMN_METADATA -DSQLITE_THREADSAFE=1 \
        -Wl,-soname,libmindanki_sqlite3.so \
        "$tmp/sqlite-amalgamation-$SQLITE_VERSION/sqlite3.c" -o "$CACHE_DIR/libmindanki_sqlite3.so" -lpthread -ldl -lm
    rm -rf "$tmp"
fi

cd "$PKG_DIR"

# Linking: the distro lib (-lsqlite3, added by GRDB's module map) lacks the snapshot
# symbols; our full build is added as an extra linker input under a distinct soname to
# satisfy them. Running: LD_PRELOAD puts our build first in the global symbol scope, so
# *every* sqlite3_* call binds to the same (complete) SQLite copy.
LIB="$CACHE_DIR/libmindanki_sqlite3.so"
swift build --build-tests -Xlinker "$LIB" -Xlinker -rpath -Xlinker "$CACHE_DIR"
LD_PRELOAD="$LIB" swift test --skip-build "$@"
