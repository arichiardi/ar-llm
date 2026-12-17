#!/usr/bin/env bash
# deck.sh: state manager for the marp-deck skill.
#
# The deck workspace is the state: slides.md, themes/, assets/ are the
# source; deck.json records what has been rendered and reviewed.
#
# deck.sh does NOT render. Rendering is the Marp CLI's job (see SKILL.md).
# After a successful render, call `mark-render` so the state knows about it;
# it refuses to record when the expected output files are missing.
#
# Commands:
#   deck.sh new DIR --slides N [--size 16:9|4:3] [--lang en]
#   deck.sh mark-render DIR images|pdf|pptx|html
#   deck.sh record DIR --slide N --verdict pass|fail --summary TEXT
#   deck.sh status DIR

set -euo pipefail

die() { echo "deck.sh: $*" >&2; exit 1; }

# --- helpers ---------------------------------------------------------------

require_jq() { command -v jq >/dev/null 2>&1 || die "jq is required"; }

hash_file() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    die "need shasum or sha256sum to hash files"
  fi
}

hash_stdin() {
  if command -v shasum >/dev/null 2>&1; then
    shasum -a 256 | awk '{print $1}'
  else
    sha256sum | awk '{print $1}'
  fi
}

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

deck_json() { echo "$1/deck.json"; }

# Atomic deck.json update: deck.sh state_set DIR [jq args...] '<jq filter>'
state_set() {
  local dir="$1"
  shift
  local filter="${@: -1}"
  local args=("${@:1:$# - 1}")
  local j tmp
  j="$(deck_json "$dir")"
  [[ -f "$j" ]] || die "no deck.json in $dir (run deck.sh new first)"
  tmp="$(mktemp "${j}.tmp.XXXXXX")"
  jq ${args[@]+"${args[@]}"} "$filter" "$j" > "$tmp"
  mv "$tmp" "$j"
}

# Hash of slides.md plus every theme CSS and asset file. Any change to a
# shared resource changes this hash, which invalidates all slide reviews.
source_hash() {
  local dir="$1" f
  {
    hash_file "$dir/slides.md"
    find "$dir/themes" -type f -name '*.css' 2>/dev/null | sort |
      while IFS= read -r f; do hash_file "$f"; done
    find "$dir/assets" -type f 2>/dev/null | sort |
      while IFS= read -r f; do hash_file "$f"; done
  } | hash_stdin
}

# Page count: number of bare `---` separators after the closing front
# matter, plus one. The file must open with a front-matter block.
page_count() {
  local file="$1" sep=0 state=0 line
  while IFS= read -r line; do
    [[ "$line" =~ ^[[:space:]]*$ ]] && continue
    if (( state == 0 )) && [[ "$line" == "---" ]]; then state=1; continue; fi
    if (( state == 1 )) && [[ "$line" == "---" ]]; then state=2; continue; fi
    if (( state == 2 )) && [[ "$line" == "---" ]]; then sep=$((sep + 1)); fi
  done < "$file"
  echo $((sep + 1))
}

# --- commands ---------------------------------------------------------------

cmd_new() {
  local dir="${1:-}"
  [[ -n "$dir" ]] || die "usage: deck.sh new DIR --slides N [--size 16:9|4:3] [--lang en]"
  shift
  local slides="" size="16:9" lang="en"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --slides) slides="$2"; shift 2 ;;
      --size)   size="$2"; shift 2 ;;
      --lang)   lang="$2"; shift 2 ;;
      *) die "unknown flag: $1" ;;
    esac
  done
  [[ "$slides" =~ ^[0-9]+$ ]] && (( slides > 0 )) || die "--slides expects a positive integer"
  [[ -e "$dir" ]] && die "$dir already exists (refusing to overwrite a deck)"
  mkdir -p "$dir/assets" "$dir/qa" "$dir/themes"

  local md="$dir/slides.md" i
  {
    printf -- '---\nmarp: true\ntheme: default\nsize: %s\npaginate: true\n---\n' "$size"
    for (( i = 1; i <= slides; i++ )); do
      (( i > 1 )) && printf -- '\n---\n'
      printf '\n## Slide %s: <!-- TODO: one idea for this slide -->\n\n- <!-- TODO -->\n' "$i"
    done
  } > "$md"

  local j; j="$(deck_json "$dir")"
  jq -n \
    --argjson slides "$slides" --arg size "$size" --arg lang "$lang" \
    --arg sh "$(source_hash "$dir")" --arg ts "$(now)" \
    '{slides: $slides, size: $size, language: $lang,
      source_hash: $sh, render: null, reviews: {}, updated: $ts}' > "$j"
  echo "workspace ready: $dir"
}

cmd_mark_render() {
  local dir="${1:-}" fmt="${2:-}"
  [[ -n "$dir" && -n "$fmt" ]] || die "usage: deck.sh mark-render DIR images|pdf|pptx|html"
  require_jq
  local md="$dir/slides.md"
  [[ -f "$md" ]] || die "no $md (run deck.sh new first)"
  [[ -f "$(deck_json "$dir")" ]] || die "no deck.json in $dir"

  # Verify the render the agent just ran actually produced output, then
  # record its hash so `status` can judge freshness against the source.
  local out count rh
  case "$fmt" in
    images)
      out="$dir/qa"
      count="$(find "$out" -maxdepth 1 \( -name '*.png' -o -name '*.jpeg' \) 2>/dev/null | wc -l | tr -d ' ')"
      (( count > 0 )) || die "no images in $out; record nothing"
      rh="$(cd "$out" && ls -1 | sort | while IFS= read -r f; do hash_file "$f"; done | hash_stdin)"
      ;;
    pdf)  out="$dir/deck.pdf";   [[ -f "$out" ]] || die "no $out; record nothing"; count=1; rh="$(hash_file "$out")" ;;
    pptx) out="$dir/deck.pptx";  [[ -f "$out" ]] || die "no $out; record nothing"; count=1; rh="$(hash_file "$out")" ;;
    html) out="$dir/deck.html";  [[ -f "$out" ]] || die "no $out; record nothing"; count=1; rh="$(hash_file "$out")" ;;
    *) die "unknown format: $fmt (use images, pdf, pptx, or html)" ;;
  esac

  local sh; sh="$(source_hash "$dir")"
  state_set "$dir" \
    --arg sh "$sh" --arg rh "$rh" --arg fmt "$fmt" --arg ts "$(now)" \
    --argjson count "$count" \
    '.source_hash=$sh | .render={hash:$rh, format:$fmt, count:$count, source_hash:$sh, at:$ts} | .updated=$ts'
  echo "recorded render $fmt: $count page(s), hash ${rh:0:12}"
}

cmd_record() {
  local dir="${1:-}"
  [[ -n "$dir" ]] || die "usage: deck.sh record DIR --slide N --verdict pass|fail --summary TEXT"
  shift
  local slide="" verdict="" summary=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --slide)   slide="$2"; shift 2 ;;
      --verdict) verdict="$2"; shift 2 ;;
      --summary) summary="$2"; shift 2 ;;
      *) die "unknown flag: $1" ;;
    esac
  done
  [[ "$verdict" == pass || "$verdict" == fail ]] || die "--verdict must be pass or fail"
  [[ "$slide" =~ ^[0-9]+$ ]] || die "--slide expects an integer"
  [[ -n "$summary" ]] || die "--summary is required (one line, what you saw)"
  local md="$dir/slides.md"
  [[ -f "$md" ]] || die "no $md"
  local n; n="$(page_count "$md")"
  (( slide >= 1 && slide <= n )) || die "slide $slide is out of range (deck has $n pages)"
  require_jq

  local sh; sh="$(source_hash "$dir")"
  state_set "$dir" \
    --arg s "$slide" --arg v "$verdict" --arg m "$summary" --arg sh "$sh" --arg ts "$(now)" \
    '.source_hash=$sh | .reviews[$s]={verdict:$v, summary:$m, source_hash:$sh, at:$ts} | .updated=$ts'
  echo "slide $slide: $verdict"
}

cmd_status() {
  local dir="${1:-}"
  [[ -n "$dir" ]] || die "usage: deck.sh status DIR"
  require_jq
  local j; j="$(deck_json "$dir")"
  [[ -f "$j" ]] || die "no deck.json in $dir (run deck.sh new first)"
  local md="$dir/slides.md"
  [[ -f "$md" ]] || die "no $md"

  local n sh rh fmt
  n="$(page_count "$md")"
  sh="$(source_hash "$dir")"
  rh="$(jq -r '.render.hash // "none"' "$j")"
  fmt="$(jq -r '.render.format // "none"' "$j")"

  local render_state="none"
  if [[ "$fmt" != "none" ]]; then
    local rendered_sh
    rendered_sh="$(jq -r '.render.source_hash // ""' "$j")"
    if [[ "$rendered_sh" == "$sh" ]]; then render_state="fresh"; else render_state="stale"; fi
  fi

  printf 'pages:  %s\n' "$n"
  printf 'source: %s\n' "${sh:0:12}"
  printf 'render: %s (%s, hash %s)\n' "$fmt" "$render_state" "${rh:0:12}"

  local i v fs issues=()
  for (( i = 1; i <= n; i++ )); do
    v="$(jq -r --arg s "$i" '.reviews[$s].verdict // "unreviewed"' "$j")"
    fs="$(jq -r --arg s "$i" --arg sh "$sh" \
      '.reviews[$s] as $r | if $r == null then "missing" elif $r.source_hash != $sh then "stale" else "fresh" end' "$j")"
    printf 'slide %s: %s (%s)\n' "$i" "$v" "$fs"
    if [[ "$v" != "pass" || "$fs" != "fresh" ]]; then
      issues+=("slide $i $v/$fs")
    fi
  done

  if [[ "$render_state" != "fresh" ]]; then
    issues+=("render $render_state")
  fi

  if (( ${#issues[@]} == 0 )); then
    echo "ready: yes"
    return 0
  fi
  echo "ready: no (${#issues[@]} open: ${issues[*]})"
  return 1
}

# --- entrypoint ---------------------------------------------------------------

cmd="${1:-}"
[[ -n "$cmd" ]] || die "no command (use new, mark-render, record, or status)"
shift
case "$cmd" in
  new)         cmd_new "$@" ;;
  mark-render) cmd_mark_render "$@" ;;
  record)      cmd_record "$@" ;;
  status)      cmd_status "$@" ;;
  *) die "unknown command: $cmd (use new, mark-render, record, or status)" ;;
esac
