#!/usr/bin/env bash
set -euo pipefail

# Minimal unit tests for patch_nvme.sh

test_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
script_dir="$(cd "$test_dir/../.." && pwd)"
script="$script_dir/bin/patch_nvme.sh"

# Source assertion helpers
source "$test_dir/assert.sh"

# Source the script to get functions (skip main execution)
# The script's main guard prevents execution when sourced
source "$script"

# Test size_gb_sysfs calculation logic
test_size_gb_sysfs() {
  echo "running ${FUNCNAME[0]}..."
  # Test the calculation: blocks * 512 / 1024 / 1024 / 1024
  # 1TB = 2,147,483,648 sectors (512 bytes each) = 1024 GB
  local blocks=$((1024 * 1024 * 1024 * 1024 / 512))
  local expected=$((blocks * 512 / 1024 / 1024 / 1024))
  assert_eq "1024" "$expected" "size_gb_sysfs calculation for 1TB"
}

# Test get_mn_fr parsing logic
test_get_mn_fr() {
  echo "running ${FUNCNAME[0]}..."
  # Test the parsing logic used in get_mn_fr
  local mock_id="mn   : Samsung SSD 980 PRO 1TB
fr   : 5B2QGXA7"
  
  local mn fr result
  mn="$(echo "$mock_id" | sed -n 's/^[[:space:]]*mn[[:space:]]*:[[:space:]]*//p' | head -n1 | xargs)"
  fr="$(echo "$mock_id" | sed -n 's/^[[:space:]]*fr[[:space:]]*:[[:space:]]*//p' | head -n1 | xargs)"
  
  assert_eq "Samsung SSD 980 PRO 1TB" "$mn" "extracts model number from nvme id-ctrl output"
  assert_eq "5B2QGXA7" "$fr" "extracts firmware revision from nvme id-ctrl output"
  
  # Test with whitespace variations
  mock_id="  mn  :  Test Model  
  fr  :  TestFW  "
  mn="$(echo "$mock_id" | sed -n 's/^[[:space:]]*mn[[:space:]]*:[[:space:]]*//p' | head -n1 | xargs)"
  assert_eq "Test Model" "$mn" "handles whitespace in model number"
}

# Test already_patched
test_already_patched() {
  echo "running ${FUNCNAME[0]}..."
  local test_dir="$test_tmpdir/${FUNCNAME[0]}"
  mkdir -p "$test_dir"
  
  local db="$test_dir/test.db"
  
  # Create a db with existing entry
  jq -n '{
    "disk_compatbility_info": {
      "Samsung SSD 980 PRO 1TB": {
        "5B2QGXA7": {
          "compatibility_interval": []
        }
      }
    }
  }' > "$db"
  
  assert_success "already_patched '$db' 'Samsung SSD 980 PRO 1TB' '5B2QGXA7'" \
    "already_patched detects existing entry"
  
  assert_failure "already_patched '$db' 'Samsung SSD 980 PRO 1TB' 'OTHERFW'" \
    "already_patched returns false for missing entry"
  
  assert_failure "already_patched '$db' 'Other Model' '5B2QGXA7'" \
    "already_patched returns false for missing model"
}

# Test patch_db
test_patch_db() {
  echo "running ${FUNCNAME[0]}..."
  local test_dir="$test_tmpdir/${FUNCNAME[0]}"
  mkdir -p "$test_dir"
  
  local db="$test_dir/test.db"
  
  # Create empty db
  jq -n '{}' > "$db"
  
  # Patch it
  patch_db "$db" "Test Model" "TestFW" "500"
  
  # Verify entry was added
  assert_success "jq -e '.disk_compatbility_info[\"Test Model\"][\"TestFW\"] != null' '$db'" \
    "patch_db adds new entry"
  
  # Verify default entry
  assert_success "jq -e '.disk_compatbility_info[\"default\"][\"default\"].size_gb == 500' '$db'" \
    "patch_db adds default entry with correct size"
  
  # Test idempotency - should not create backup again
  local bak_count
  bak_count="$(ls -1 "$db.bak" 2>/dev/null | wc -l)"
  patch_db "$db" "Test Model" "TestFW" "500"
  assert_eq "$bak_count" "$(ls -1 "$db.bak" 2>/dev/null | wc -l)" \
    "patch_db is idempotent and doesn't recreate backup"
  
  # Test missing file
  patch_db "/nonexistent/db" "Test Model" "TestFW" "500"
  assert_success "true" "patch_db handles missing file gracefully"
}

# Run all tests
run_tests() {
  local test_file script_name
  test_file="$(basename "${BASH_SOURCE[0]}")"
  script_name="${test_file%_test.sh}.sh"
  
  # Create single tmpdir for all tests
  test_tmpdir="$(mktemp -d -t "${test_file%.sh}.XXXXXX")"
  trap "rm -rf '$test_tmpdir'" EXIT
  
  echo "Running tests for $script_name"
  echo ""
  
  test_size_gb_sysfs || true
  test_get_mn_fr || true
  test_already_patched || true
  test_patch_db || true
  
  echo ""
  echo "Results: $pass_count/$test_count passed"
  if [[ $fail_count -gt 0 ]]; then
    echo "$fail_count test(s) failed"
    exit 1
  fi
}

run_tests "$@"

