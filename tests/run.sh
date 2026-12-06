#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
for file in backend/*.sh; do sh -n "$file"; done
chmod +x tests/mock_system.py
python3 tests/test_backend.py
python3 tests/test_daemon.py
