#!/usr/bin/env bash
# Escape a string for interpolation into an Emacs Lisp string literal.
# Source this file, then wrap each argument in command substitution:
#   "(my-fn \"$(elisp_escape "$ARG")\")"
# Backslashes and double quotes are escaped; everything else passes
# through unchanged. Trailing newlines are stripped by the command
# substitution, which is harmless for the values the skill scripts
# interpolate.
elisp_escape() {
  local s="$1"
  s="${s//\\/\\\\}"
  s="${s//\"/\\\"}"
  printf '%s' "$s"
}