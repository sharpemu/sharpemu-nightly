#!/usr/bin/env bash
# Copyright (C) 2026 SharpEmu Emulator Project
# SPDX-License-Identifier: GPL-2.0-or-later

set -euo pipefail

if [ "$#" -ne 2 ]; then
  echo "usage: $0 <owner/repo> <readme path>" >&2
  exit 2
fi

repo="$1"
readme="$2"
server="${GITHUB_SERVER_URL:-https://github.com}"
start_marker='<!-- download-links:start -->'
end_marker='<!-- download-links:end -->'

if ! tr -d '\r' < "${readme}" | grep -qxF "${start_marker}" ||
   ! tr -d '\r' < "${readme}" | grep -qxF "${end_marker}"; then
  echo "${readme} has no download-links markers." >&2
  exit 1
fi

section="$(mktemp)"
updated="$(mktemp)"
trap 'rm -f "${section}" "${updated}"' EXIT

latest() {
  STREAM="$1" gh api "repos/${repo}/releases?per_page=100" --jq '
    [.[] | select(.draft | not) | select(.tag_name | test("^" + env.STREAM + "-[0-9a-f]{7,40}$"))]
    | sort_by(.published_at) | last
    | select(. != null)
    | ((.body // "") | [scan("(?m)^([A-Za-z]+): *(.+)$")] | map({key: .[0], value: .[1]}) | from_entries) as $fields
    | [.html_url, (.assets[0].name // ""), (.assets[0].browser_download_url // ""),
       ($fields.Source // ""), ($fields.Commit // ""), ($fields.Committed // "")]
    | @tsv'
}

build() {
  local stream="$1" label="$2" note="$3"
  local page asset url source commit committed
  IFS=$'\t' read -r page asset url source commit committed < <(latest "${stream}") || true

  if [ -z "${url:-}" ]; then
    printf -- '- **%s**: no nightly build is available right now.\n' "${label}"
    return
  fi

  printf -- '- **[%s](%s)** · `%s`%s  \n' "${label}" "${url}" "${asset}" "${note}"
  printf -- '  Built from [`%s`](%s/%s/commit/%s) on %s · [release notes](%s)\n' \
    "${commit:0:7}" "${server}" "${source}" "${commit}" "${committed%%T*}" "${page}"
}

{
  printf '## Download links\n\n'
  printf 'The newest nightly build for each platform. This list updates itself after every build.\n\n'
  printf '### Windows\n\n'
  build win-x64 "Download for Windows (x64)" ""
  printf '\n### Linux\n\n'
  build linux-x64 "Download for Linux (x64)" ""
  printf '\n### macOS\n\n'
  build osx-x64-app "Download the macOS app" " — the \`.app\` bundle; pick this one if you are unsure."
  build osx-x64 "Download the macOS folder build" " — the same build as a plain folder that runs the \`SharpEmu\` executable."
  printf '\nLooking for an older build? [All nightly builds](%s/%s/releases) stay on the releases page until their CI artifact expires.\n' \
    "${server}" "${repo}"
} > "${section}"

awk -v section="${section}" -v start="${start_marker}" -v end="${end_marker}" '
  { sub(/\r$/, "") }
  $0 == start {
    print
    print ""
    while ((getline line < section) > 0) print line
    print ""
    skipping = 1
    next
  }
  $0 == end { skipping = 0 }
  !skipping { print }
' "${readme}" > "${updated}"

cat "${updated}" > "${readme}"
