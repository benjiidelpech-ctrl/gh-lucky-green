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

  # No control byte other than the newline may reach a terminal, whatever the fixture holds.
  n=$((n + 1))
  case "$got_out" in
    *[$'\001'-$'\010'$'\013'-$'\037'$'\177']*)
      failed=$((failed + 1)); echo "FAIL $name:no_control_byte" ;;
    *) echo "PASS $name:no_control_byte" ;;
  esac

  # A report (not an error) must carry one source line per API call made, and must be
  # replayable offline from the data it kept, with identical output and exit code.
  case "$got_out" in
    "gh-lucky-green  "* | "{"*)
      n=$((n + 1))
      if [ "${got_out#\{}" != "$got_out" ]; then
        nsrc=$(printf '%s\n' "$got_out" | jq '.sources | length' 2>/dev/null || echo "?")
      else
        # shellcheck disable=SC2086
        src_out=$(env FAKE_GH_DIR="$PWD/$dir" FAKE_GH_LOG=/dev/null ${envs[@]+"${envs[@]}"} ./gh-lucky-green $args --sources 2>&1)
        nsrc=$(printf '%s\n' "$src_out" | grep -c '^  source  ' || true)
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
      case " $args " in *" --sources "*) jflag="$jflag --sources" ;; esac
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

# A saved run that was altered must be refused, not replayed.
tamper() { # tamper NAME EXPECTED_MESSAGE SHELL_COMMAND_RUN_IN_THE_SAVED_DIR [CASE]
  n=$((n + 1))
  td=$(mktemp -d)
  env FAKE_GH_DIR="$PWD/test/cases/${4:-flaky}" FAKE_GH_LOG=/dev/null ./gh-lucky-green -R o/r --keep "$td" >/dev/null 2>&1
  (cd "$td" && eval "$3")
  t_out=$(env FAKE_GH_DIR=/nonexistent ./gh-lucky-green --from-data "$td" 2>&1)
  t_rc=$?
  rm -rf "$td"
  if [ "$t_rc" = 2 ] && [ "$t_out" = "$2" ]; then
    echo "PASS replay:$1"
  else
    failed=$((failed + 1))
    echo "FAIL replay:$1 (rc want=2 got=$t_rc)"
    printf '%s\n' "$t_out" | sed 's/^/    /' | head -5
  fi
}
swap() { echo "sed -e '$1' calls.tsv >c.new && mv c.new calls.tsv"; }
tamper altered_path "gh-lucky-green: replay data differs at call 3: saved repos/o/r/actions/runs/999/attempts/1/jobs?per_page=100, needed repos/o/r/actions/runs/101/attempts/1/jobs?per_page=100" "$(swap '3s#runs/101#runs/999#')"
tamper truncated "gh-lucky-green: replay data ends after 2 calls, the run needs more" "$(swap '3,$d')"
tamper status_200_to_403 "gh-lucky-green: replay data inconsistent at call 9: calls.tsv says 403 but 009.json exists" "$(swap '9s#\t200#\t403#')"
tamper status_403_err_and_json "gh-lucky-green: replay data inconsistent at call 9: calls.tsv says 403 but 009.json exists" "$(swap '9s#\t200#\t403#'); echo 'gh: Forbidden (HTTP 403)' >009.err"
tamper err_missing "gh-lucky-green: replay data inconsistent at call 9: calls.tsv says 403 but 009.err is missing" "$(swap '9s#\t200#\t403#'); rm 009.json"
tamper extra_line "gh-lucky-green: replay data has an extra line after the 9 calls the run made: line 10" "printf 'repos/o/r/extra\t200\n' >>calls.tsv"
tamper missing_json "gh-lucky-green: replay data inconsistent at call 3: calls.tsv says 200 but 003.json is missing" "rm 003.json"
# A saved run that went through the 502 fallback: its failed call cannot be rewritten into something else.
tamper fallback_502_to_404 "gh-lucky-green: replay data has an extra line after the 3 calls the run made: line 4" "$(swap '3s#\t502#\t404#')" jobs_502_then_30
tamper fallback_502_to_200 "gh-lucky-green: replay data inconsistent at call 3: calls.tsv says 200 but 003.json is missing" "$(swap '3s#\t502#\t200#')" jobs_502_then_30
tamper fallback_drop_page "gh-lucky-green: replay data differs at call 5: saved repos/o/r/actions/runs/11/attempts/2/jobs?per_page=100, needed repos/o/r/actions/runs/11/attempts/1/jobs?per_page=30&page=2" "$(swap '5d'; echo 'rm 005.json; mv 006.json 005.json')" jobs_502_then_30

# Progress goes to stderr only: stdout (text and --json) is the same with it forced on or off,
# and nothing is printed on stderr unless asked for (here stderr is not a terminal).
check() { # check NAME CONDITION_RC
  n=$((n + 1))
  if [ "$2" -eq 0 ]; then echo "PASS $1"; else failed=$((failed + 1)); echo "FAIL $1"; fi
}
for flags in "" "--json"; do
  base="env FAKE_GH_DIR=$PWD/test/cases/unstarted FAKE_GH_LOG=/dev/null LUCKY_GREEN_NOW_EPOCH=1797552000"
  # shellcheck disable=SC2086
  on_out=$($base LUCKY_GREEN_PROGRESS=1 ./gh-lucky-green -R o/r $flags 2>"$PWD/.err.on")
  # shellcheck disable=SC2086
  off_out=$($base LUCKY_GREEN_PROGRESS=0 ./gh-lucky-green -R o/r $flags 2>"$PWD/.err.off")
  # shellcheck disable=SC2086
  tty_off_out=$($base ./gh-lucky-green -R o/r $flags 2>"$PWD/.err.default")
  [ "$on_out" = "$off_out" ] && [ "$on_out" = "$tty_off_out" ]; check "progress:stdout_identical${flags:+_json}" $?
  grep -q '^gh-lucky-green: read 2 of 2 rerun runs' "$PWD/.err.on" && grep -q '^gh-lucky-green: listed 2 of 2 runs' "$PWD/.err.on"; check "progress:lines_on_stderr${flags:+_json}" $?
  [ ! -s "$PWD/.err.off" ] && [ ! -s "$PWD/.err.default" ]; check "progress:silent_unless_asked${flags:+_json}" $?
  rm -f "$PWD/.err.on" "$PWD/.err.off" "$PWD/.err.default"
done

# Saved data from before runner_id, steps and created_at were read (or without them): replayed without
# error, and the new list stays empty rather than guessing; the flake is still found.
od=$(mktemp -d)
env FAKE_GH_DIR="$PWD/test/cases/unstarted" FAKE_GH_LOG=/dev/null LUCKY_GREEN_NOW_EPOCH=1797552000 ./gh-lucky-green -R o/r --keep "$od" >/dev/null 2>&1
for f in "$od"/[0-9][0-9][0-9].json; do
  jq 'if .jobs then .jobs |= map(del(.runner_id, .runner_name, .steps, .created_at)) else . end' "$f" >"$f.new" && mv "$f.new" "$f"
done
old_out=$(env FAKE_GH_DIR=/nonexistent ./gh-lucky-green --from-data "$od" 2>&1); old_rc=$?
old_json=$(env FAKE_GH_DIR=/nonexistent ./gh-lucky-green --from-data "$od" --json 2>&1)
rm -rf "$od"
[ "$old_rc" = 1 ] && [ "${old_out#*verdict: FLAKY (2 jobs, 10.2 min lost)}" != "$old_out" ] && [ "${old_out#*cancelled before}" = "$old_out" ] &&
  [ "$(printf '%s' "$old_json" | jq -c '.cancelled_before_runner')" = "[]" ]; check "replay:old_data_without_new_fields" $?

# Text that comes from the repository (job names, workflow names, error messages) is untrusted:
# control characters and escape sequences become "?" in the text report (also with --sources,
# progress and error messages on stderr); --json keeps the value, correctly escaped.
cc="env FAKE_GH_DIR=$PWD/test/cases/control_chars FAKE_GH_LOG=/dev/null LUCKY_GREEN_NOW_EPOCH=1797552000"
for extra in "" "--sources"; do
  # shellcheck disable=SC2086
  c_out=$($cc LUCKY_GREEN_PROGRESS=1 ./gh-lucky-green -R o/r $extra 2>&1)
  case "$c_out" in *[$'\001'-$'\010'$'\013'-$'\037'$'\177']*) bad=1 ;; *) bad=0 ;; esac
  [ "$bad" = 0 ]; check "control:no_control_byte_in_text${extra:+_sources}" $?
  printf '%s\n' "$c_out" | grep -qE '^fake'; [ $? -ne 0 ]; check "control:no_fake_line${extra:+_sources}" $?
done
c_json=$($cc ./gh-lucky-green -R o/r --json 2>&1)
[ "$(printf '%s' "$c_json" | jq -r '.flaky[0].job')" = "$(printf 'f\tg\033[2J\nfake3: y')" ] &&
  [ "$(printf '%s' "$c_json" | jq -r '.flaky[0].workflow')" = "$(printf 'W\033[1mF\nfake2: x.yml')" ]; check "control:json_keeps_original" $?
bad_arg=$(./gh-lucky-green -R o/r --days $'1\033[2J\nfake: x' 2>&1)
case "$bad_arg" in *[$'\001'-$'\010'$'\013'-$'\037'$'\177']*) bad=1 ;; *) bad=0 ;; esac
[ "$bad" = 0 ] && [ "${bad_arg#*gh-lucky-green: --days must be}" != "$bad_arg" ]; check "control:no_control_byte_in_error" $?

bad_dir=$(./gh-lucky-green --from-data $'/nonexistent\033[2J\nfake: x' 2>&1)
case "$bad_dir" in *[$'\001'-$'\010'$'\013'-$'\037'$'\177']*) bad=1 ;; *) bad=0 ;; esac
[ "$bad" = 0 ] && [ "${bad_dir#*cannot read a saved run in}" != "$bad_dir" ]; check "control:no_control_byte_in_die" $?

# NUL and invisible marks (soft hyphen, zero-width space, left-to-right and right-to-left marks,
# byte order mark, tag characters) also become "?" in the text report; the check is on raw bytes
# because a shell variable cannot hold a NUL.
iv=$(mktemp)
for extra in "" "--sources"; do
  # shellcheck disable=SC2086
  env FAKE_GH_DIR="$PWD/test/cases/invisible_chars" FAKE_GH_LOG=/dev/null LUCKY_GREEN_NOW_EPOCH=1797552000 ./gh-lucky-green -R o/r $extra >"$iv" 2>&1
  nul=$(LC_ALL=C tr -cd '\000' <"$iv" | wc -c | tr -d ' ')
  inv=0
  for pat in $'\xc2\xad' $'\xd8\x9c' $'\xe2\x80\x8b' $'\xe2\x80\x8e' $'\xe2\x80\x8f' $'\xef\xbb\xbf' $'\xf3\xa0\x81\x81' $'\xc2\x9b'; do
    LC_ALL=C grep -qF "$pat" "$iv" && inv=1
  done
  [ "$nul" = 0 ] && [ "$inv" = 0 ]; check "control:no_nul_no_invisible${extra:+_sources}" $?
done
rm -f "$iv"
# Replay of a saved run whose repository name and paths carry an escape sequence: --sources is clean too.
fd=$(mktemp -d)
env FAKE_GH_DIR="$PWD/test/cases/control_chars" FAKE_GH_LOG=/dev/null LUCKY_GREEN_NOW_EPOCH=1797552000 ./gh-lucky-green -R o/r --keep "$fd" >/dev/null 2>&1
sed "s#^repo=o/r#repo=o/r"$'\033[2J'"#" "$fd/meta" >"$fd/meta.new" && mv "$fd/meta.new" "$fd/meta"
sed "s#repos/o/r/#repos/o/r"$'\033[2J'"/#" "$fd/calls.tsv" >"$fd/calls.new" && mv "$fd/calls.new" "$fd/calls.tsv"
fr=$(./gh-lucky-green --from-data "$fd" --sources 2>&1)
case "$fr" in *[$'\001'-$'\010'$'\013'-$'\037'$'\177']*) bad=1 ;; *) bad=0 ;; esac
[ "$bad" = 0 ] && [ "${fr#*  source    GET repos/o/r?[2J/actions/runs}" != "$fr" ]; check "control:no_control_byte_in_replayed_sources" $?
rm -rf "$fd"

# The same job name twice in one attempt cannot be paired: the answer must not depend on the order of the ids.
hp="env FAKE_GH_LOG=/dev/null LUCKY_GREEN_NOW_EPOCH=1797552000"
h1=$($hp FAKE_GH_DIR="$PWD/test/cases/homonym_only" ./gh-lucky-green -R o/r 2>&1); h1rc=$?
h2=$($hp FAKE_GH_DIR="$PWD/test/cases/homonym_reversed" ./gh-lucky-green -R o/r 2>&1); h2rc=$?
[ "$h1" = "$h2" ] && [ "$h1rc" = "$h2rc" ]; check "homonym:order_independent" $?
j1=$($hp FAKE_GH_DIR="$PWD/test/cases/homonym_only" ./gh-lucky-green -R o/r --json 2>&1)
j2=$($hp FAKE_GH_DIR="$PWD/test/cases/homonym_reversed" ./gh-lucky-green -R o/r --json 2>&1)
[ "$j1" = "$j2" ]; check "homonym:order_independent_json" $?

if [ "$n" -eq 0 ]; then
  echo "BLOCKED: no test case found" >&2
  exit 2
fi
echo "$((n - failed))/$n passed"
[ "$failed" -eq 0 ]
