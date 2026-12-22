#!/usr/bin/env bash
# Run shellcheck on wp-clone and the test files. uvx downloads the pinned
# version on first use and caches it; nothing is installed.
#
# Fails on warnings and errors only. Style notes are not checked.
set -euo pipefail

if ! command -v uvx >/dev/null 2>&1; then
  echo "Error: 'uvx' is required to run shellcheck (https://docs.astral.sh/uv/)." >&2
  exit 1
fi

cd "$(dirname "${BASH_SOURCE[0]}")/.."
uvx --quiet --from shellcheck-py==0.12.0.1 shellcheck -S warning \
  wp-clone tests/run.sh tests/lint.sh tests/stub/ddev
echo "shellcheck: no warnings"
