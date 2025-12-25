#!/usr/bin/env bash
set -euo pipefail

# Run all tests in the tests directory

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
tests_dir="$script_dir/tests"

# Find and run all test files
find "$tests_dir" -name '*_test.sh' -type f | sort | while read -r test_file; do
  echo ""
  echo "=== Running $(basename "$test_file") ==="
  bash "$test_file"
done

echo ""
echo "All tests passed!"

