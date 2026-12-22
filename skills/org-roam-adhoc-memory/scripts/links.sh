#!/usr/bin/env bash
# Show links/backlinks for an org-roam node
# Usage: links.sh --id UUID [outgoing|incoming|both]
#        links.sh --title "Title" [outgoing|incoming|both]
set -uo pipefail
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
. "$SCRIPT_DIR/elisp-escape.sh"
if [ $# -lt 2 ]; then
  echo '{"error":"Usage: links.sh --id UUID | --title TITLE [direction]"}' >&2
  exit 1
fi
DIR="${3:-both}"
# Escape for interpolation into elisp string literals below.
ARG="$(elisp_escape "$2")"
case "$1" in
  --id)    "$SCRIPT_DIR/query.sh" "(org-roam-pi-links \"$ARG\" nil \"$DIR\")" ;;
  --title) "$SCRIPT_DIR/query.sh" "(org-roam-pi-links nil \"$ARG\" \"$DIR\")" ;;
  *)       echo '{"error":"Unknown flag: '$1'. Use --id or --title"}' >&2; exit 1 ;;
esac
