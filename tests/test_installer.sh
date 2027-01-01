#!/bin/bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
test_tmp="$(mktemp -d)"
trap 'rm -rf "$test_tmp"' EXIT

make_stub() {
  printf '#!/bin/sh\nexit 0\n' > "$1"
  chmod +x "$1"
}

check_missing_curl_hint() {
  local manager="$1"
  local expected="$2"
  local case_dir="$test_tmp/$manager"
  local output status

  mkdir -p "$case_dir/bin" "$case_dir/home"
  ln -s "$(command -v dirname)" "$case_dir/bin/dirname"
  make_stub "$case_dir/bin/$manager"

  set +e
  output="$(HOME="$case_dir/home" PATH="$case_dir/bin" /bin/bash "$repo_root/install.sh" 2>&1)"
  status=$?
  set -e

  if [ "$status" -eq 0 ]; then
    printf 'FAIL: %s installer unexpectedly succeeded without curl\n' "$manager" >&2
    return 1
  fi
  if [[ "$output" != *"$expected"* ]]; then
    printf 'FAIL: %s hint did not contain %s\n%s\n' "$manager" "$expected" "$output" >&2
    return 1
  fi
  printf 'PASS: %s prerequisite hint\n' "$manager"
}

check_dnf_installer_smoke() {
  local case_dir="$test_tmp/dnf-smoke"
  local output tool

  mkdir -p "$case_dir/bin" "$case_dir/home"
  for tool in dirname mkdir cp sed; do
    ln -s "$(command -v "$tool")" "$case_dir/bin/$tool"
  done
  for tool in dnf curl tar obs-cmd; do
    make_stub "$case_dir/bin/$tool"
  done

  if ! output="$(HOME="$case_dir/home" PATH="$case_dir/bin" /bin/bash "$repo_root/install.sh" 2>&1)"; then
    printf 'FAIL: dnf installer smoke test failed\n%s\n' "$output" >&2
    return 1
  fi
  if [[ "$output" != *'sudo dnf install ffmpeg'* || "$output" != *'RPM Fusion'* ]]; then
    printf 'FAIL: dnf ffmpeg hint is missing\n%s\n' "$output" >&2
    return 1
  fi
  if [ ! -f "$case_dir/home/.config/REAPER/Scripts/ReapOBS/reapobs_toggle_recording.lua" ] ||
     [ ! -f "$case_dir/home/.config/REAPER/Data/toolbar_icons/reapobs_toggle.png" ]; then
    printf 'FAIL: dnf installer smoke test did not install scripts and icon\n' >&2
    return 1
  fi
  local config_file="$case_dir/home/.config/REAPER/Scripts/ReapOBS/reapobs_config.lua"
  if ! grep -q '^AUTO_IMPORT_VIDEO = true$' "$config_file" ||
     ! grep -q '^  AUTO_IMPORT_VIDEO = AUTO_IMPORT_VIDEO,$' "$config_file"; then
    printf 'FAIL: installer corrupted AUTO_IMPORT_VIDEO config entries\n' >&2
    return 1
  fi
  printf 'PASS: dnf installer smoke test\n'
}

check_missing_curl_hint dnf 'sudo dnf install curl'
check_missing_curl_hint apt 'sudo apt install curl'
check_missing_curl_hint apt-get 'sudo apt-get install curl'
check_dnf_installer_smoke
