# gh-lucky-green

A pull request turns green after someone clicks "Re-run failed jobs". Was it fixed, or was it lucky?
A job that fails at one attempt and passes at the next, on the same commit, is flaky: it costs
minutes on every rerun and hides real failures behind "just rerun it".

`gh lucky-green` reads the rerun history of a repository and lists those jobs: how many times each
one flaked, how many minutes the failed attempts burned, when it last happened, and a run to open.

Similar extensions exist (gh-flaky, gh-flakefinder, gh-flaky-detect) and the core idea is the same.
What this one adds: a hard request budget (default 300) that reads `/rate_limit` and stops cleanly,
a plain "sampled N of M runs" note whenever the result is partial, and no local cache or file written.

## Install

```
gh extension install benjiidelpech-ctrl/gh-lucky-green
```

Requires only the `gh` CLI, authenticated, with read access to the repository. It needs `jq`, which
comes with most systems and CI images.

## Usage

```
gh lucky-green [-R owner/repo] [--days N] [--workflow NAME|FILE] [--max-requests N] [--json]
```

- `--days N`: runs created in the last N days (default 14).
- `--workflow W`: one workflow, by file (`ci.yml`) or by name (`CI`).
- `--max-requests N`: API request budget (default 300). The tool stops there and says so.
- `--json`: one JSON object with the same information.

Exit codes: `0` no flaky job found, `1` flaky job(s) found, `2` API or runtime error, `3` not enough
data to say (no rerun run could be inspected: the verdict is `NOT ENOUGH DATA` with the reason, never
`NONE FOUND`), `64` invalid option value (`--days` must be 1 to 400, `--max-requests` 1 to 5000).

Without `-R`, the repository comes from the `origin` remote of the current directory (a github.com URL).

## What counts as a flake

For one workflow run (one commit), a job is flaky when it ended in `failure` or `timed_out` at some
attempt and in `success` at a later attempt. Jobs are matched by name. A job that was cancelled or
skipped, that is still red at its last attempt (only a job that is green at the end counts), or whose name changed between attempts is not counted.

"Runs green only after a rerun" counts the inspected runs that finished green although an earlier
attempt had a failed job.

## Examples

Real output on a public repository (`cli/cli`, a run that needed three attempts to release):

```
$ gh lucky-green -R cli/cli --days 5
gh-lucky-green  cli/cli  since 2026-12-13 (5 days)
sampled 958 of 958 runs; 8 reran (attempt > 1), 8 inspected; requests: 27
green only after a rerun: 1 of 8 inspected

WORKFLOW        JOB      FLAKES  MIN LOST  LAST SEEN   EXAMPLE
deployment.yml  release  1       2.9       2026-12-16  https://github.com/cli/cli/actions/runs/49898843460/attempts/1
verdict: FLAKY (1 job, 2.9 min lost)
```

Restrict to one workflow (real output, same repository; 4 requests instead of 27):

```
$ gh lucky-green -R cli/cli --days 14 --workflow deployment.yml
gh-lucky-green  cli/cli  since 2026-12-04 (14 days)  workflow=deployment.yml
sampled 3 of 3 runs; 1 reran (attempt > 1), 1 inspected; requests: 4
green only after a rerun: 1 of 1 inspected

WORKFLOW        JOB      FLAKES  MIN LOST  LAST SEEN   EXAMPLE
deployment.yml  release  1       2.9       2026-12-16  https://github.com/cli/cli/actions/runs/49898843460/attempts/1
verdict: FLAKY (1 job, 2.9 min lost)
```

Cap the budget and read JSON (real output, trimmed). When the cap cuts the sample, the output says
so instead of pretending to be complete:

```
$ gh lucky-green -R cli/cli --days 5 --max-requests 12 --json
{
  "flaky": [ { "job": "release", "workflow": "deployment.yml", "flakes": 1, "minutes_lost": 2.9, ... } ],
  "partial": true,
  "partial_reason": "request budget of 12 reached; raise --max-requests for a fuller picture",
  "requests": 11,
  "runs": { "total": 958, "listed": 400, "rerun": 4, "inspected": 3, ... },
  ...
}
```

## What it reads, sends and stores

- Reads: the GitHub REST API, through the token of your `gh` login. Three endpoints: the list of
  workflow runs, the jobs of each attempt of the runs that were rerun, and your rate limit.
  Only `GET` requests are made, and no GraphQL request. Without `-R`, the repository is read from
  `git remote get-url origin`, which makes no request at all.
- Sends: nothing anywhere else. No telemetry, no analytics, no other host than the GitHub API that
  `gh` already talks to.
- Stores: nothing. Intermediate data lives in a temporary directory removed on exit.

## Cost and honesty about the sample

- The tool spends at most `--max-requests` requests (default 300) and always keeps 5 requests of your
  rate limit unspent. If the limit is too low it stops with exit code `2` and tells you when it resets.
- Roughly a third of the budget goes to listing runs, the rest to reading rerun runs, newest first.
  A run that was attempted N times costs N requests.
- The header always says what was looked at: `sampled N of M runs`, how many reran, how many were
  inspected. A partial sample is flagged with a `note:` line (and `"partial": true` in JSON). That
  includes reruns that could not be read and attempts cut at 100 jobs.
- Listing is the slow part: GitHub takes a few seconds per page of 100 runs.

## Limits

- GitHub returns at most 1000 runs per query, and counts at most 2500 (shown as `2500+`). On a busy
  repository, narrow with `--days` or `--workflow`.
- Only reruns of the same run are seen. A flake that was "fixed" by pushing a new commit leaves no trace.
- Jobs are matched by name between attempts. Renamed jobs and matrix entries with changing names are
  not matched. An attempt that lists no jobs cannot be judged.
- Only the first 100 jobs of each attempt are read; the sample is then reported as partial.
- Minutes lost are the wall-clock duration of the failed attempts (start to completion), not billed minutes.
- A window with zero flakes found in a partial sample does not prove there are none.

## Tests

`test/run.sh` runs every case in `test/cases/` against a fake `gh` and JSON fixtures: no network, no token.

## More

https://runtally-tools.bdelpech.chatgpt.site/?via=cc-ghext
