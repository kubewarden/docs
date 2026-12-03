#!/usr/bin/env bash
#
# Check the attribute lines of code blocks in AsciiDoc files.
#
# The standard form for a code block is [source,LANG], with named entries
# last, for example [source,yaml,subs="+attributes"]. The script finds the
# attribute lines before each ---- or .... block and reports these forms:
#
#   short       [,LANG]           The style is empty.
#   named       [subs=...,LANG]   A named entry is in position 1.
#   space       [source, LANG]    A space follows a comma.
#   langstyle   [LANG]            LANG is in the style position. Asciidoctor
#                                 does not know the style, and the block has
#                                 no language.
#   unclosed    A code block header is inside a code block, directly before
#               the closing delimiter. Usually a block before it is not
#               closed.
#
# Asciidoctor gives each entry in an attribute list a position, also named
# entries. A comma inside double quotes does not separate entries.
#
# The script does not look at lines inside verbatim blocks (----, ....,
# ```, ++++, ////). It looks at lines inside example blocks (====) and
# other compound blocks, because they can contain code blocks.
#
# Usage:
#   ./scripts/check-source-blocks.sh [--mode enforce|report]
#                                    [--format text|plain] [PATH...]
#
#   --mode enforce   Report each problem and exit with 1 if there is one.
#                    This is the default.
#   --mode report    Report each problem and exit with 0.
#   --format text    Messages for people. In GitHub Actions, also write an
#                    error annotation for each problem. This is the default.
#   --format plain   One "file:line:kind" line for each problem, for tests.
#   PATH             Files or directories to check. The default is "docs"
#                    and "shared".
#
# Generated reference partials are not checked. Upstream repositories
# generate them. See "Generated reference documentation" in AGENTS.md.
#
# Symbolic links are not checked, so that each file is checked only once.
# Give the path of the link target to check it.

set -euo pipefail

mode=enforce
format=text
paths=()

usage() {
  sed -n '2,/^$/s/^# \{0,1\}//p' "${BASH_SOURCE[0]}" >&2
  exit 2
}

while (($#)); do
  case "$1" in
    --mode) (($# >= 2)) || { echo "Missing value for $1" >&2; usage; }; mode=$2; shift 2 ;;
    --format) (($# >= 2)) || { echo "Missing value for $1" >&2; usage; }; format=$2; shift 2 ;;
    -h|--help) usage ;;
    --) shift; paths+=("$@"); break ;;
    -*) echo "Unknown option: $1" >&2; usage ;;
    *) paths+=("$1"); shift ;;
  esac
done

[[ $mode == enforce || $mode == report ]] || { echo "Unknown mode: $mode" >&2; usage; }
[[ $format == text || $format == plain ]] || { echo "Unknown format: $format" >&2; usage; }
((${#paths[@]})) || paths=(docs shared)

generated='/partials/(crd-reference|kwctl-cli-reference|policy-server-cli-reference|kubectl-plugin-cli-reference|wpgen-cli-reference)\.adoc$'

files=()
while IFS= read -r -d '' f; do
  [[ $f =~ $generated ]] || files+=("$f")
done < <(find "${paths[@]}" -type f -name '*.adoc' -print0 | sort -z)

if ((${#files[@]} == 0)); then
  echo "No .adoc files found in: ${paths[*]}" >&2
  exit 2
fi

status=0
awk -v format="$format" -v gha="${GITHUB_ACTIONS:-}" '
# Split an attribute list (without the brackets) into entries. A comma
# inside double quotes does not separate entries. Return the count and
# set spaced=1 if whitespace follows an unquoted comma.
function split_attrs(s, out,    n, i, c, cur, inq) {
  n = 0; cur = ""; inq = 0; spaced = 0
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (c == "\"") inq = !inq
    if (c == "," && !inq) {
      if (substr(s, i + 1, 1) ~ /[ \t]/) spaced = 1
      out[++n] = trim(cur); cur = ""; continue
    }
    cur = cur c
  }
  out[++n] = trim(cur)
  return n
}
function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
function is_named(e) { return e ~ /^[A-Za-z0-9_-]+=/ }
# The style part of a positional entry, without #id, .role and %option.
function style_of(e) { sub(/[#.%].*$/, "", e); return e }
function is_lang(e) { return e ~ /^[A-Za-z][A-Za-z0-9_+-]*$/ }

# Rebuild an attribute list in the standard form.
function suggest(e, n, lang, first,    out, i) {
  out = "[source," lang
  for (i = first; i <= n; i++) if (e[i] != "") out = out "," e[i]
  return out "]"
}

# Classify one attribute line. Set the global sug to the suggested form.
function classify(line,    inner, e, n, s1, i) {
  sug = ""
  if (line !~ /^\[.*\]$/ || line ~ /^\[\[/) return ""
  inner = substr(line, 2, length(line) - 2)
  n = split_attrs(inner, e)
  if (is_named(e[1])) {
    if (n >= 2 && is_lang(e[2])) {
      sug = "[source," e[2] "," e[1]
      for (i = 3; i <= n; i++) if (e[i] != "") sug = sug "," e[i]
      sug = sug "]"
      return "named"
    }
    return ""
  }
  s1 = style_of(e[1])
  if (s1 == "") {
    if (e[1] == "" && n >= 2 && is_lang(e[2])) { sug = suggest(e, n, e[2], 3); return "short" }
    return ""
  }
  if (s1 == "source") {
    if (spaced) {
      sug = "[" e[1]
      for (i = 2; i <= n; i++) sug = sug "," e[i]
      sug = sug "]"
      return "space"
    }
    return ""
  }
  if (s1 in known) return ""
  if (is_lang(s1)) { sug = suggest(e, n, s1, 2); return "langstyle" }
  return ""
}

function report(file, line, kind, text, fix,    msg) {
  problems++
  count[kind]++
  if (format == "plain") { print file ":" line ":" kind; return }
  msg = kind ": " text
  if (fix != "") msg = msg ". Use " fix
  if (kind == "unclosed") {
    if (text == "eof") msg = "unclosed: verbatim block opened at line " line " is not closed"
    else msg = "unclosed: a code block header is inside a code block. Check that the block before line " line " is closed"
  }
  print file ":" line ": " msg
  if (gha == "true") print "::error file=" file ",line=" line "::" msg
}

BEGIN {
  split("source listing literal verse quote mermaid plantuml graphviz ditaa stem latexmath asciimath pass comment example sidebar abstract partintro NOTE TIP IMPORTANT CAUTION WARNING normal discrete", k, " ")
  for (i in k) known[k[i]] = 1
  problems = 0
}

FNR == 1 {
  if (prevfile != "" && vopen != "") report(prevfile, vline, "unclosed", "eof", "")
  prevfile = FILENAME; vopen = ""; vline = 0; nattr = 0; prevhdr = 0
}

{
  line = $0
  sub(/\r$/, "", line)

  # Inside a verbatim block: look only for the closing delimiter.
  if (vopen != "") {
    closes = (vopen == "```") ? (line ~ /^```[ \t]*$/) : (line == vopen)
    if (closes) {
      if (prevhdr) report(FILENAME, prevhdr, "unclosed", "", "")
      vopen = ""; vline = 0; prevhdr = 0; nattr = 0
      next
    }
    prevhdr = 0
    if (classify(line) != "" || line ~ /^\[source(,[^]]*)?\]$/) prevhdr = FNR
    next
  }

  # Openers of verbatim blocks.
  if (line ~ /^(----+|\.\.\.\.+)$/) {
    for (i = 1; i <= nattr; i++) {
      kind = classify(attr[i])
      if (kind != "") report(FILENAME, attrline[i], kind, attr[i], sug)
    }
    vopen = line; vline = FNR; nattr = 0; prevhdr = 0
    next
  }
  if (line ~ /^```/) { vopen = "```"; vline = FNR; nattr = 0; next }
  if (line ~ /^(\+\+\+\++|\/\/\/\/+)$/) { vopen = line; vline = FNR; nattr = 0; next }

  # Collect the attribute lines before a block. Blank lines, block titles
  # and other attribute lines do not stop the collection.
  if (line ~ /^\[.*\]$/ && line !~ /^\[\[/) { attr[++nattr] = line; attrline[nattr] = FNR; next }
  if (line ~ /^[ \t]*$/ || line ~ /^\.[^. \t]/ || line ~ /^\[\[.*\]\]$/) next
  nattr = 0
}

END {
  if (prevfile != "" && vopen != "") report(prevfile, vline, "unclosed", "eof", "")
  if (format != "plain") {
    printf "Checked code block headers: %d problem(s)", problems
    if (problems) {
      printf " ("
      sep = ""
      for (kind in count) { printf "%s%s=%d", sep, kind, count[kind]; sep = ", " }
      printf ")"
    }
    print ""
  }
  exit (problems > 0)
}
' "${files[@]}" || status=$?

if [[ $mode == report && $status -eq 1 ]]; then
  exit 0
fi
exit "$status"
