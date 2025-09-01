#!/usr/bin/env bash
set -euo pipefail

if ! command -v lddtree >/dev/null 2>&1; then
  echo "Installing pax-utils for lddtree..."
  sudo apt-get update && sudo apt-get install -y pax-utils
fi
if ! command -v strace >/dev/null 2>&1; then
  echo "Installing strace..."
  sudo apt-get update && sudo apt-get install -y strace
fi

if [[ $# -lt 1 ]]; then
  echo "Usage: $0 /path/to/app [args...]"
  exit 1
fi

APP="$1"; shift || true
if [[ ! -x "$APP" ]]; then
  echo "ERROR: $APP is not executable"
  exit 1
fi

OUTDIR="${OUTDIR:-./dep-scan}"
mkdir -p "$OUTDIR"

echo "[1/4] Collecting startup dependencies via lddtree..."
# -l prints only the library paths
lddtree -l "$APP" 2>/dev/null | sed 's/ (.*)//' | sort -u > "$OUTDIR/startup_libs.txt"

echo "[2/4] Tracing runtime file activity with strace (exercise the app now)..."
STRACE_LOG="$OUTDIR/strace.txt"
# Ignore errors from the app (we just want the trace)
set +e
strace -f -e trace=openat,open,stat,statx,access,readlink -o "$STRACE_LOG" "$APP" "$@"
RET=$?
set -e
echo "App exited with status $RET (this is fine)."

echo "[3/4] Extracting .so files actually touched at runtime..."
# Robustly match .so and versioned .so paths
grep -oE '"/[^"]+\.so([.0-9a-zA-Z_-]+)?"' "$STRACE_LOG" \
  | tr -d '"' | sort -u > "$OUTDIR/runtime_libs.txt" || true

echo "[4/4] Building reports..."
# dlopen-only = runtime minus startup
comm -13 "$OUTDIR/startup_libs.txt" "$OUTDIR/runtime_libs.txt" > "$OUTDIR/dlopen_only_libs.txt" || true
# union of startup + runtime
sort -u "$OUTDIR/startup_libs.txt" "$OUTDIR/runtime_libs.txt" > "$OUTDIR/all_libs.txt"

# Map files to packages (best-effort; missing entries may be in ld.so.cache or not on disk)
if command -v dpkg >/dev/null 2>&1; then
  xargs -rI{} dpkg -S "{}" 2>/dev/null < "$OUTDIR/all_libs.txt" \
    | sed 's/:.*//' | sort -u > "$OUTDIR/packages.txt"
else
  : > "$OUTDIR/packages.txt"
fi

echo
echo "Reports written in $OUTDIR:"
echo "  - startup_libs.txt         (DT_NEEDED transitive at startup)"
echo "  - runtime_libs.txt         (observed at runtime via strace)"
echo "  - dlopen_only_libs.txt     (likely plugin/feature-triggered)"
echo "  - all_libs.txt             (union)"
echo "  - packages.txt             (apt packages owning those files)"
echo
echo "Tip: Install on target with: sudo apt-get install \$(cat $OUTDIR/packages.txt)"