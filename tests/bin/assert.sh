#!/usr/bin/env bash
# Minimal assertion helpers for bash tests

# Test counters (shared state)
test_count=0
pass_count=0
fail_count=0

assert_eq() {
  local expected="$1"
  local actual="$2"
  local msg="${3:-}"
  ((test_count++))
  if [[ "$expected" == "$actual" ]]; then
    ((pass_count++))
    echo "✓ $msg"
  else
    ((fail_count++))
    echo "✗ $msg (expected: '$expected', got: '$actual')" >&2
  fi
}

assert_success() {
  local cmd="$1"
  local msg="${2:-}"
  ((test_count++))
  if eval "$cmd" >/dev/null 2>&1; then
    ((pass_count++))
    echo "✓ $msg"
  else
    ((fail_count++))
    echo "✗ $msg" >&2
  fi
}

assert_failure() {
  local cmd="$1"
  local msg="${2:-}"
  ((test_count++))
  if ! eval "$cmd" >/dev/null 2>&1; then
    ((pass_count++))
    echo "✓ $msg"
  else
    ((fail_count++))
    echo "✗ $msg" >&2
  fi
}

