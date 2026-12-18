#!/usr/bin/env bash
# FAST entry point: the whole suite, offline, a few seconds.
cd "$(dirname "$0")" || exit 2
bash test/run.sh
