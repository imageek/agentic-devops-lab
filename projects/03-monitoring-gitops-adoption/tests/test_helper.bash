# shellcheck shell=bash
# Loaded by every .bats file with `load test_helper`.

# 1.5.0 added `run -N` (expected exit status).
bats_require_minimum_version 1.5.0

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export PROJECT_DIR

# Same pin as scripts/render.sh.
YQ_IMAGE=mikefarah/yq:4.54.3

# Reads a YAML stream on stdin and prints it as one JSON array.
yq_json() {
  docker run --rm -i "$YQ_IMAGE" -o=json ea '[.]'
}

# Shared jq definitions, so each check reads as one line.
# shellcheck disable=SC2016  # $k and $n are jq variables, not shell ones
readonly JQ_DEFS='
  def objs: .[] | select(. != null);
  def kind($k): objs | select(.kind == $k);
  def named($k; $n): kind($k) | select(.metadata.name == $n);
'

# assert_jq FILE FILTER
#   FILTER must output true. On failure, prints the filter.
assert_jq() {
  jq -e "$JQ_DEFS $2" "$1" >/dev/null || {
    echo "not true: $2"
    return 1
  }
}

# assert_equal ACTUAL EXPECTED
#   Exact comparison that prints a diff on failure.
assert_equal() {
  if [[ "$1" != "$2" ]]; then
    echo "-- expected (-) vs actual (+):"
    diff -u <(printf '%s\n' "$2") <(printf '%s\n' "$1") | tail -n +3
    return 1
  fi
}
