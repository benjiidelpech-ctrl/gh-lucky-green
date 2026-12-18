#!/usr/bin/env bash
# Offline test runner. Each directory test/cases/NAME holds:
#   args  command-line arguments      rc   expected exit code
#   out   expected stdout+stderr      env  optional KEY=VALUE lines
#   api/  fixtures served by the fake gh in test/bin (no network is used)
set -u
cd "$(dirname "$0")/.."
export PATH="$PWD/test/bin:$PATH"

n=0
failed=0
for dir in test/cases/*/; do
  name=$(basename "$dir")
  n=$((n + 1))
  args=$(cat "$dir/args")
  want_rc=$(cat "$dir/rc" 2>/dev/null || echo "?")
  want_out=$(cat "$dir/out" 2>/dev/null || echo "<missing out file>")
  envs=()
  [ -f "$dir/env" ] && while IFS= read -r l; do [ -n "$l" ] && envs+=("$l"); done <"$dir/env"
  log=$(mktemp)
  # shellcheck disable=SC2086
  got_out=$(env FAKE_GH_DIR="$PWD/$dir" FAKE_GH_LOG="$log" ${envs[@]+"${envs[@]}"} ./gh-lucky-green $args 2>&1)
  got_rc=$?
  rm -f "$log"
  if [ "$got_rc" = "$want_rc" ] && [ "$got_out" = "$want_out" ]; then
    echo "PASS $name"
  else
    failed=$((failed + 1))
    echo "FAIL $name (rc want=$want_rc got=$got_rc)"
    diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got_out") | sed 's/^/    /' | head -20
  fi
done

if [ "$n" -eq 0 ]; then
  echo "BLOCKED: no test case found" >&2
  exit 2
fi
echo "$((n - failed))/$n passed"
[ "$failed" -eq 0 ]
