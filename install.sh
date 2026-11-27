#!/bin/sh
# Install vmssh into a prefix. The tool is a script plus its lib/, so this
# copies both rather than symlinking: a symlinked lib/ breaks the moment the
# clone is moved or deleted.
set -eu

PROGRAM=vmssh
SRC_DIR=$(cd -- "$(dirname -- "$0")" && pwd)
PREFIX="${PREFIX:-$HOME/.local}"

usage() {
  cat <<EOF
usage: ./install.sh [--prefix DIR] [--uninstall]

  --prefix DIR   install under DIR (default: $PREFIX)
                 binary goes to DIR/bin/$PROGRAM, library to DIR/lib/$PROGRAM
  --uninstall    remove only what this installer created
  -h, --help     this message
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --prefix)
      [ $# -ge 2 ] || { echo "--prefix needs a directory" >&2; exit 2; }
      PREFIX=$2
      shift 2
      ;;
    --uninstall)
      rm -f "$PREFIX/bin/$PROGRAM"
      rm -rf "$PREFIX/lib/$PROGRAM"
      printf 'removed %s and %s\n' "$PREFIX/bin/$PROGRAM" "$PREFIX/lib/$PROGRAM"
      exit 0
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

[ -f "$SRC_DIR/bin/$PROGRAM" ] || {
  echo "install.sh: cannot find bin/$PROGRAM next to this script" >&2
  exit 1
}

mkdir -p "$PREFIX/bin" "$PREFIX/lib"
install -m 755 "$SRC_DIR/bin/$PROGRAM" "$PREFIX/bin/$PROGRAM"

rm -rf "$PREFIX/lib/$PROGRAM"
mkdir -p "$PREFIX/lib/$PROGRAM"
cp -R "$SRC_DIR/lib/core" "$SRC_DIR/lib/backends" "$PREFIX/lib/$PROGRAM/"

printf 'installed %s\n' "$PREFIX/bin/$PROGRAM"

case ":$PATH:" in
  *":$PREFIX/bin:"*) ;;
  *) printf 'note: %s is not on your PATH\n' "$PREFIX/bin" ;;
esac
