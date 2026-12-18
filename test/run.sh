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
  ncalls=$(wc -l <"$log" | tr -d ' ')
  rm -f "$log"
  if [ "$got_rc" = "$want_rc" ] && [ "$got_out" = "$want_out" ]; then
    echo "PASS $name"
  else
    failed=$((failed + 1))
    echo "FAIL $name (rc want=$want_rc got=$got_rc)"
    diff <(printf '%s\n' "$want_out") <(printf '%s\n' "$got_out") | sed 's/^/    /' | head -20
  fi

  # A report (not an error) must carry one source line per API call made, and must be
  # replayable offline from the data it kept, with identical output and exit code.
  case "$got_out" in
    "gh-lucky-green  "* | "{"*)
      n=$((n + 1))
      if [ "${got_out#\{}" != "$got_out" ]; then
        nsrc=$(printf '%s\n' "$got_out" | jq '.sources | length' 2>/dev/null || echo "?")
      else
        nsrc=$(printf '%s\n' "$got_out" | grep -c '^  source  ' || true)
      fi
      if [ "$nsrc" = "$ncalls" ]; then
        echo "PASS $name:sources ($ncalls calls)"
      else
        failed=$((failed + 1))
        echo "FAIL $name:sources (calls made=$ncalls, source lines=$nsrc)"
      fi
      n=$((n + 1))
      kd=$(mktemp -d)
      jflag=""
      case " $args " in *" --json "*) jflag="--json" ;; esac
      # shellcheck disable=SC2086
      kept_out=$(env FAKE_GH_DIR="$PWD/$dir" FAKE_GH_LOG=/dev/null ${envs[@]+"${envs[@]}"} ./gh-lucky-green $args --keep "$kd" 2>&1)
      kept_rc=$?
      # shellcheck disable=SC2086
      replay_out=$(env FAKE_GH_DIR=/nonexistent FAKE_GH_LOG=/dev/null ./gh-lucky-green --from-data "$kd" $jflag 2>&1)
      replay_rc=$?
      rm -rf "$kd"
      if [ "$kept_rc" = "$got_rc" ] && [ "$kept_out" = "$got_out" ] &&
         [ "$replay_rc" = "$got_rc" ] && [ "$replay_out" = "$got_out" ]; then
        echo "PASS $name:replay"
      else
        failed=$((failed + 1))
        echo "FAIL $name:replay (rc run=$got_rc keep=$kept_rc replay=$replay_rc)"
        diff <(printf '%s\n' "$got_out") <(printf '%s\n' "$replay_out") | sed 's/^/    /' | head -10
      fi ;;
  esac
done

if [ "$n" -eq 0 ]; then
  echo "BLOCKED: no test case found" >&2
  exit 2
fi
echo "$((n - failed))/$n passed"
[ "$failed" -eq 0 ]
