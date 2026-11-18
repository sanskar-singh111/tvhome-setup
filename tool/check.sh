#!/bin/sh
# What CI's "Analyze and test" job checks, run locally before every push: tool/check.sh
# CI leaves out golden tests (Linux renders text differently); here they run too, so this is a superset.
set -eu
cd "$(dirname "$0")/.."
echo "== format"; dart format --output=none --set-exit-if-changed lib test tool
echo "== analyze"; flutter analyze
echo "== tests"; flutter test
echo "== all checks passed"
