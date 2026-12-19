# gh-lucky-green

A pull request turns green after someone clicks "Re-run failed jobs". Was it fixed, or was it lucky?
A job that fails at one attempt and passes at the next, on the same commit, is flaky: it costs
minutes on every rerun and hides real failures behind "just rerun it".

`gh lucky-green` reads the rerun history of a repository and lists those jobs: how many times each
one flaked, how many minutes the failed attempts burned, when it last happened, and a run to open.

Similar extensions exist (gh-flaky, gh-flakefinder, gh-flaky-detect) and the core idea is the same.
What this one adds: a hard request budget (default 300) that reads `/rate_limit` and stops cleanly,
a plain "sampled N of M runs" note whenever the result is partial, and no local cache (a file is written only if you pass `--keep`).

## Install

```
gh extension install benjiidelpech-ctrl/gh-lucky-green
```

Requires the `gh` CLI, authenticated, with read access to the repository, and `jq` (`jq` comes with
most systems and CI images). It is a bash script and also calls the usual command-line tools of
macOS and Linux: `git` (only to read the `origin` remote when `-R` is not given), `awk`, `sed`,
`grep`, `mktemp`, `date`, `wc`, `cut`, `tr`, `head`, `cp`, `mv`, `rm` and `mkdir`. It installs and
downloads nothing else. The oldest `jq` it works with has not been determined: it was run with
`jq` 1.8.2 only.

## Usage

```
gh lucky-green [-R owner/repo] [--days N] [--workflow NAME|FILE] [--max-requests N] [--json] [--sources] [--keep DIR]
gh lucky-green --from-data DIR [--json] [--sources]
```

- `--days N`: runs created since the start of the calendar day (UTC) N days ago (default 14). The
  window is therefore between N and N+1 days long, depending on the time of day; the report prints
  the exact date (`since 2026-12-04`).
- `--workflow W`: one workflow, by file (`ci.yml`) or by name (`CI`).
- `--max-requests N`: API request budget (default 300). The tool stops there and says so. The
  `rate_limit` read, which GitHub does not count, is not part of the budget but is counted in
  `requests:` (and listed with `--sources`).
- `--json`: one JSON object with the same information (it always carries the `sources`).
- `--sources`: also list every API request made, one `source` line each (see Evidence). Without it
  the report ends with one line giving the number of requests.
- `--keep DIR`: also save the raw API responses in `DIR` (see Evidence).
- `--from-data DIR`: replay a saved `--keep` directory, offline. Only `--json` and `--sources` can be added.

Exit codes: `0` no flaky job found, `1` flaky job(s) found, `2` API or runtime error, `3` not enough
data to say (no rerun run could be inspected, or the read was incomplete and nothing was found, see
"An incomplete read is not NONE FOUND"; the verdict is `NOT ENOUGH DATA` with the reason, never
`NONE FOUND`; also when a job name is repeated within an attempt and no other flake is found, see
"Same job name twice in one attempt"), `64` invalid option value (`--days` must be 1 to 400, `--max-requests` 1 to 5000, `-R` an `owner/repo` or a github.com address).

Without `-R`, the repository comes from the `origin` remote of the current directory (a github.com URL).

`-R` takes `owner/repo`, or the address as pasted from the browser or the "Code" button:
`https://github.com/owner/repo`, `http://`, `www.github.com`, `github.com/owner/repo`, a trailing `.git`
or `/`, a path after the repository (`/actions/runs/1`), `?tab=readme` or `#readme`, and
`git@github.com:owner/repo.git`. The answer is the same as for `-R owner/repo`. Only github.com is
read: another host, a port, credentials in the address, a repository named `.` or `..`, or a value with a
control character (a newline included) is refused with exit code `64` and no API call. An empty `-R ""`
is refused too (`64`): it does not fall back to the `origin` remote, leave `-R` out for that. Since 0.1.10
a repository that is not `owner/repo` exits `64` (it was `2` before).

Progress: reading a repository can take minutes (see Cost). When stderr is a terminal, one line per
listed page and per rerun run read goes to stderr. `LUCKY_GREEN_PROGRESS=1` forces it (for example
when stderr is redirected), `LUCKY_GREEN_PROGRESS=0` turns it off. stdout and `--json` are the same
with or without it.

## What counts as a flake

For one workflow run (one commit), a job is flaky when it ended in `failure` or `timed_out` at some
attempt and in `success` at a later attempt. Jobs are matched by name (if a name appears more than
once in one attempt, the job is left out, see below). A job that was skipped, that is
still red at its last attempt (only a job that is green at the end counts), or whose name changed
between attempts is not counted. A job that was `cancelled` is never a flake: see the next section
for the one case that is reported apart, and what is left out.

A job that has a `needs:` list of the other jobs and `if: always()` (a "final" job that gates a merge)
turns red when any of them is only cancelled, and it then shows up in the list of unstable jobs under
its own name. On a repository with such a job, queue cancellations alone can give `FLAKY` and exit
code `1`, while the section below says that a report made only of cancellations is `NONE FOUND`
and exits `0`: look at the `evidence` line of that job and at the jobs it waits for.

"Runs green only after a rerun" counts the inspected runs that finished green although an earlier
attempt had a failed job.

## Cancelled before a runner started

A second, separate list shows the jobs that, at some attempt of a run, ended `cancelled` without ever
having had a runner (`runner_id` 0 or null) and without a single step, and that were `success` at
the last attempt of that run. They are reported as "cancelled before a runner started, then green on
a rerun", with the time they sat in the queue (job creation to completion, added up over the
attempts, in `MIN WAITING`).

What this is not:

- It is not a flake and it is not counted with them: not in `FLAKES`, not in `MIN LOST`, not in
  `green only after a rerun`, not in the verdict, not in the exit code. A report with only such jobs
  is `NONE FOUND` and exits `0`; the list is information, so that a CI gate on exit code `1` keeps
  meaning "a job failed and then passed".
- It does not say why. A job that never got a machine can be waiting for capacity, but a person can
  also cancel a queued job, and a concurrency group or a workflow cancel can do it too. The tool
  reads only the job's own fields, so it states what it saw and nothing about the cause.
- A cancelled job that did start (it has a runner, or at least one step) is not counted anywhere:
  a person or a timeout may have stopped it while it was running, which says nothing about the queue.
- A job still red or cancelled at its last attempt, and a job whose data lacks `runner_id`, `steps`
  or `created_at` (saved data from an older version, for instance), is not counted: the tool does not
  guess a missing field.

A job can be in both lists. If a job is cancelled before a runner at attempt 1, `failure` at attempt 2
and `success` at attempt 3, it is a flake (the failed attempt 2 counts in `FLAKES` and `MIN LOST`) and
it is also in this list (the queue time of attempt 1 counts in `MIN WAITING`). The two figures count
different attempts of the same job, so they are never added together: `MIN LOST` is the time the failed
attempts ran, `MIN WAITING` is the time the cancelled attempts waited without a runner, added up over
all those attempts.

In `--json` the list is `cancelled_before_runner` (always present, `[]` when empty), with `runs`,
`minutes_waiting`, `last_seen`, `example_url` and `evidence` for each job.

## Same job name twice in one attempt

Attempts are paired by job name. When one attempt of a run holds two jobs with the same name (two
reusable-workflow calls, for instance), the tool cannot tell which job of the next attempt is the
rerun of which, so it does not guess: that name, in that run, is left out of the flakes, out of the
cancelled list and out of the minutes, and it is not counted in `green only after a rerun`. It is
said apart, naming the run and the attempts:

```
same job name more than once in one attempt, so its attempts cannot be paired: 1 job name left out of the flakes, the cancelled list and the minutes
  homonym   ci.yml t  run 1: 2 jobs with this name in attempts 1, 2  [https://github.com/o/r/actions/runs/1]
```

If no other flake is found, the verdict is `NOT ENOUGH DATA` (exit code `3`), never `NONE FOUND`,
because a run that could not be judged is not a run without a flake. If another flake is found, the
verdict is `FLAKY` as usual and the left-out names are still listed. The result does not depend on
the order in which GitHub returns the jobs. The same record read twice (same job `id` on two pages)
is not a repeated name and counts once.

In `--json` the key `homonymous_jobs` (always present, `[]` when empty) lists, for each name, its
`runs` with `run_id`, `run_url`, `attempts` and `count`. Compared with 0.1.7 this key is the only
new one; in a report with no other flake the existing `verdict` becomes `NOT_ENOUGH_DATA`, with
`abstain_reason` filled and `basis` explaining it.

## An incomplete read is not NONE FOUND

The tool can say `NONE FOUND` only about runs it read. If a rerun run could not be read (an API
error that the fallback to pages of 30 did not cure), if the request budget or the rate limit stopped
the work before every rerun run was read, or before every run was listed, then:

- with at least one flake already proved: `FLAKY`, exit code `1`, unchanged, with the `note: partial sample` line;
- with no flake: `NOT ENOUGH DATA`, exit code `3` (text and JSON `NOT_ENOUGH_DATA`), and the verdict line
  says how many rerun runs were not read, why, and what to do: run again, or raise `--max-requests`,
  or wait for the rate limit reset.

Two more cases give `NOT ENOUGH DATA` when no flake was found (since 0.1.10): a rerun run that is still
in progress when it is read (its jobs can still fail or pass; the `note:` line says how many), and a list of
runs that stopped on an empty page while GitHub counts more runs than were listed. With a flake already
proved, both only add the `note:` line.

Without `jq` the tool stops at once with exit code `2` and says so.

A sample that is bounded by the question is not an incomplete read: `--days`, `--workflow`, and the
1000 runs GitHub returns per query. It keeps `NONE FOUND` and says its scope in the `sampled N of M
runs` line and in the `note:` line. In JSON the `partial` field is true in both cases; the verdict
tells them apart.

## A workflow filter that matches nothing

`--workflow NAME` (a workflow name, not a file) keeps the runs whose name is exactly `NAME`. If none of
the listed runs has that name, the verdict is `NOT ENOUGH DATA` and says so, instead of "no rerun".
Note that `sampled N of M runs` counts the runs of every workflow, not only the named one.

## Text from the repository

Job names, workflow names and API error messages come from other people. In the text report, in
`--sources`, in progress lines and in error messages, control characters, terminal escape sequences,
line breaks, NUL, bidirectional marks and overrides, and invisible marks (soft hyphen, Arabic letter
mark, zero-width space, left-to-right and right-to-left marks, line and paragraph separators, word
joiner and invisible operators, byte order mark, tag characters) are replaced by `?`; the zero-width
joiner and non-joiner are kept, since emoji and some scripts need them. `--json` keeps the original
value, correctly escaped. One function does this for every text output.

## Evidence

Every report gives the number of API calls it rests on (`requests:`). `--sources` lists them, and
`--keep` saves their responses, so each conclusion can be checked against the calls behind it.

The report starts with the header and the `verdict:` line; the rest follows.

- `source` lines (printed with `--sources`): one per API call really made, in order: method, path (with its query) and the HTTP
  status it returned. A call that succeeded is `200`; a failed call shows its status (`404`, `403`) or
  `error`. The number of `source` lines equals `requests:` (in JSON: `sources` has `requests` entries).
- `evidence` lines: for each flaky job and each run where it flaked, the run id, the conclusion of the
  job at every attempt, and the call range that returned them (`attempts/1..3/jobs` is attempts 1,
  2 and 3 of that run). In JSON: `flaky[].evidence[]` with `run_id`, `run_url`, `attempts` and `source`.
  Check one by hand: `gh api repos/OWNER/REPO/actions/runs/RUN_ID/attempts/N/jobs`.
- `basis` line, when no flaky job is listed: for `NONE FOUND`, the rerun runs that were inspected
  (ids) and the rule that none of them met; for `NOT ENOUGH DATA`, why the tool abstains (no run, no
  rerun, or reruns that could not be read). In JSON: `basis` and `runs.inspected_ids`.
- `--keep DIR` saves each response as `DIR/NNN.json` (`NNN.err` for a failed call), the list of calls
  in `DIR/calls.tsv` and the options and clock in `DIR/meta`. `--from-data DIR` runs the same analysis
  on those files with no network and no `gh` call: the output and the exit code are identical to the
  original run, which is how a result can be audited later.

```
gh lucky-green -R cli/cli --days 14 --workflow deployment.yml --keep ./evidence
gh lucky-green --from-data ./evidence --sources
```

## Examples

Real output on a public repository (`cli/cli`, a run that needed three attempts to release), read on 2026-12-19. The numbers move with the repository, so they are dated; the three examples were run the same day:

```
$ gh lucky-green -R cli/cli --days 5
gh-lucky-green  cli/cli  since 2026-12-14 (5 days)
verdict: FLAKY (1 job, 2.9 min lost)
sampled 1000 of 1000 runs; 11 reran (attempt > 1), 11 inspected; requests: 34
green only after a rerun: 1 of 11 inspected

WORKFLOW        JOB      FLAKES  MIN LOST  LAST SEEN   EXAMPLE
deployment.yml  release  1       2.9       2026-12-16  https://github.com/cli/cli/actions/runs/49898843460/attempts/1
  evidence  deployment.yml release  run 49898843460: attempt 1 failure -> attempt 2 failure -> attempt 3 success  [GET repos/cli/cli/actions/runs/49898843460/attempts/1..3/jobs]
sources: 34 API calls (list them with --sources, save the raw responses with --keep DIR)
```

The 34 requests behind it are listed by `--sources` (the first of them: `GET rate_limit`, then the
run list pages 1 to 10 and the job reads of the 11 rerun runs).

Restrict to one workflow and show the sources (real output, same repository and day; 5 requests instead of 34):

```
$ gh lucky-green -R cli/cli --days 14 --workflow deployment.yml --sources
gh-lucky-green  cli/cli  since 2026-12-05 (14 days)  workflow=deployment.yml
verdict: FLAKY (1 job, 2.9 min lost)
sampled 2 of 2 runs; 1 reran (attempt > 1), 1 inspected; requests: 5
green only after a rerun: 1 of 1 inspected

WORKFLOW        JOB      FLAKES  MIN LOST  LAST SEEN   EXAMPLE
deployment.yml  release  1       2.9       2026-12-16  https://github.com/cli/cli/actions/runs/49898843460/attempts/1
  evidence  deployment.yml release  run 49898843460: attempt 1 failure -> attempt 2 failure -> attempt 3 success  [GET repos/cli/cli/actions/runs/49898843460/attempts/1..3/jobs]
  source    GET rate_limit -> 200
  source    GET repos/cli/cli/actions/workflows/deployment.yml/runs?created=%3E%3D2026-12-05&per_page=100&page=1 -> 200
  source    GET repos/cli/cli/actions/runs/49898843460/attempts/1/jobs?per_page=100 -> 200
  source    GET repos/cli/cli/actions/runs/49898843460/attempts/2/jobs?per_page=100 -> 200
  source    GET repos/cli/cli/actions/runs/49898843460/attempts/3/jobs?per_page=100 -> 200
```

Cap the budget (real output, same repository and day, trimmed). When the cap stops the read before
every rerun run was read and nothing was found, the tool does not say "none found":

```
$ gh lucky-green -R cli/cli --days 5 --max-requests 12
gh-lucky-green  cli/cli  since 2026-12-14 (5 days)
verdict: NOT ENOUGH DATA (read incomplete: 1 of 4 rerun runs not read (the request budget of 12 was reached); raise --max-requests)
sampled 400 of 1000 runs; 4 reran (attempt > 1), 3 inspected; requests: 11
green only after a rerun: 0 of 3 inspected
note: partial sample, request budget of 12 reached; raise --max-requests for a fuller picture
  basis     inspected 3 of 4 rerun run(s) and found no flake, but the read stopped early: a flake may be in what was not read, nothing to conclude from
```

With `--json` the same run gives `"verdict": "NOT_ENOUGH_DATA"`, `"partial": true` and the reason in
`abstain_reason`. With `--max-requests 30` the same repository gives `FLAKY` (`release`, 1 flake) and
exit code `1`, still with `"partial": true`: a flake that was found stays found.

## What it reads, sends and stores

- Reads: the GitHub REST API, through the token of your `gh` login. Three endpoints: the list of
  workflow runs, the jobs of each attempt of the runs that were rerun, and your rate limit.
  Only `GET` requests are made, and no GraphQL request (`GH_DEBUG=api` traces exactly the calls
  that `--sources` lists). Without `-R`, the repository is read from
  `git remote get-url origin`, which makes no request at all.
- Sends: nothing anywhere else. No telemetry, no analytics, no other host than the GitHub API that
  `gh` already talks to.
- Stores: nothing, unless you pass `--keep DIR`, which writes the raw responses into that directory.
  Intermediate data lives in a temporary directory removed on exit.

## Cost and honesty about the sample

- The tool spends at most `--max-requests` requests (default 300) and always keeps 5 requests of your
  rate limit unspent. If the limit is too low it stops with exit code `2` and tells you when it resets.
- Roughly a third of the budget goes to listing runs, the rest to reading rerun runs, newest first.
  A run that was attempted N times costs N requests, plus one more for each further page of 100
  jobs of an attempt (and the extra pages of 30 described under Limits when GitHub answers a 5xx).
- The header always says what was looked at: `sampled N of M runs`, how many reran, how many were
  inspected. A partial sample is flagged with a `note:` line (and `"partial": true` in JSON). That
  includes reruns that could not be read and runs the budget left half read (those are not judged;
  with no flake found, that makes the verdict `NOT ENOUGH DATA`).
- Reading the attempts is the slow part, not listing. Measured on `go-webgpu/goffi` (2 days, 17 rerun
  runs, matrices of 65 to 71 jobs): one page of 100 runs listed in about 1 s, then about 5 s per
  attempt read (responses of about 175 KB), and about 12 s lost each time GitHub answered a 502 on a
  page of 100 jobs before the fallback to pages of 30. Local `jq` work is a few milliseconds per
  response. Requests are made one after the other, so a full default window on a repository like
  that takes several minutes: use `--days`, `--workflow` or `--max-requests` to bound it.

## Limits

- GitHub returns at most 1000 runs per query, and counts at most 2500 (shown as `2500+`). On a busy
  repository, narrow with `--days` or `--workflow`.
- Only reruns of the same run are seen. A flake that was "fixed" by pushing a new commit leaves no trace.
- Jobs are matched by name between attempts. Renamed jobs and matrix entries with changing names are
  not matched. An attempt that lists no jobs cannot be judged.
- An attempt with more than 100 jobs is read page by page until all its `total_count` jobs are in
  (a job returned on two pages counts once). If GitHub answers a 5xx on a page of 100, that attempt is
  read again from its first page, 30 jobs per page; if a page of 30 fails too, the run is reported as
  skipped, never counted as healthy. A 4xx answer does not trigger this. Every request counts in
  `--max-requests` and has its `source` line; a run whose attempts the budget could not finish is
  reported as partly read and not judged.
- Minutes lost are the wall-clock duration of the failed attempts (start to completion), not billed minutes.
- `NONE FOUND` is a statement about the runs that were read and nothing else: a sample bounded by `--days`,
  `--workflow` or the 1000-run limit says so in its header and note, and does not prove there are no flakes outside it.
  Reads that were cut short are not `NONE FOUND` at all (see "An incomplete read is not NONE FOUND").

## Tests

`bash test-fast.sh` (or `bash test/run.sh`) runs every case in `test/cases/` against a fake `gh` and JSON fixtures: no network, no token.
For every report it also checks that the `source` lines (with `--sources`) equal the calls made, and that `--keep` followed
by `--from-data` gives the identical output and exit code. Altered saved runs are refused with exit code `2` and a message
naming the faulty call: a path that differs from the call the run makes ("replay data differs at call N"),
a `calls.tsv` that stops early ("replay data ends after N calls"), a line added at the end, a status that
does not match the files (`200` without `NNN.json` or with a `NNN.err`; a failure status without
`NNN.err` or with a `NNN.json`; "replay data inconsistent at call N"). What is not checked: the saved
responses are not authenticated, so a JSON file rewritten consistently (and its status left as it was)
replays without complaint.

## More

https://runtally-tools.bdelpech.chatgpt.site/?via=cc-ghext
