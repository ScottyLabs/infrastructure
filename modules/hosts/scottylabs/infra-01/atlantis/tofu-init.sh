# shellcheck shell=bash

init_json=$(mktemp)
trap 'rm -f "$init_json"' EXIT

init_log=$(tofu init -input=false -no-color -json-into="$init_json" 2>&1) || {
  status=$?
  printf '%s\n' "$init_log" >&2
  exit "$status"
}

[ -s "$init_json" ] && jq -r '
  select(."@level" == "warn" or ."@level" == "error")
  | ."@message",
    (.diagnostic.range | select(.) | "  on \(.filename) line \(.start.line)"),
    (.diagnostic.detail // empty), ""
' "$init_json" || printf '%s\n' "$init_log"
