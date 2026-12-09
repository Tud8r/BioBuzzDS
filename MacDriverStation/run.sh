#!/usr/bin/env bash
# Starts the Mac Driver Station. First run creates .venv and installs pygame-ce.
# Extra arguments are passed through, e.g.  ./run.sh --robot 192.168.49.1
set -euo pipefail
cd "$(dirname "$0")"

if [ ! -x .venv/bin/python ]; then
  PY="$(command -v python3.12 || command -v python3.13 || command -v python3)"
  echo "Creating virtual environment with $PY ..."
  "$PY" -m venv .venv
  .venv/bin/pip install --disable-pip-version-check -q -r requirements.txt
fi

exec .venv/bin/python -m macds "$@"
