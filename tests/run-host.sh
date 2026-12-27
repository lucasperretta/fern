#!/bin/sh
# run-host: none
# Runs Fern's host tests: tests/run_host.py does the work, and --help tells how. From any folder.
exec "${PYTHON:-python3}" -B "$(dirname "$0")/run_host.py" "$@"
