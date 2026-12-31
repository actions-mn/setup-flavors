#!/usr/bin/env bash
# Tests for scripts/setup-flavors.sh using stubbed commands on PATH.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${SCRIPT_DIR}/../scripts/setup-flavors.sh"
BASH_BIN="$(command -v bash)"
WORK="$(mktemp -d)"
trap 'rm -rf "${WORK}"' EXIT

PASS=0
FAIL=0

make_stub() {
  local dir="$1" name="$2"
  mkdir -p "${dir}"
  cat > "${dir}/${name}" << 'EOF'
#!/bin/bash
printf '%s\n' "${0##*/} $*" >> "${STUB_LOG}"
exit 0
EOF
  chmod +x "${dir}/${name}"
}

setup_env() {
  local case_dir="${WORK}/$1"
  rm -rf "${case_dir}"
  mkdir -p "${case_dir}/stubs" "${case_dir}/home" "${case_dir}/minbin"
  for tool in cat mkdir chmod; do
    ln -s "$(command -v "${tool}")" "${case_dir}/minbin/${tool}"
  done
  for tool in gem bundle fontist apt-get apk sudo curl; do
    make_stub "${case_dir}/stubs" "${tool}"
  done
  # Fail loudly if anything tries to invoke curl.
  cat > "${case_dir}/stubs/curl" << 'EOF'
#!/bin/bash
printf 'CURL_CALLED %s\n' "$*" >> "${STUB_LOG}"
exit 99
EOF
  chmod +x "${case_dir}/stubs/curl"
  cat > "${case_dir}/stubs/uname" << 'EOF'
#!/bin/bash
echo "${STUB_UNAME:-Darwin}"
EOF
  chmod +x "${case_dir}/stubs/uname"
  cat > "${case_dir}/stubs/id" << 'EOF'
#!/bin/bash
echo 0
EOF
  chmod +x "${case_dir}/stubs/id"
  : > "${case_dir}/log"
  : > "${case_dir}/github_env"
  echo "${case_dir}"
}

run_script() {
  local case_dir="$1"
  shift
  env -i \
    HOME="${case_dir}/home" \
    PATH="${case_dir}/minbin:${case_dir}/stubs" \
    STUB_LOG="${case_dir}/log" \
    GITHUB_ENV="${case_dir}/github_env" \
    RUNNER_OS="${RUNNER_OS:-Linux}" \
    STUB_UNAME="${STUB_UNAME:-Darwin}" \
    EXTRA_FLAVORS="${EXTRA_FLAVORS:-}" \
    GITHUB_PACKAGES_TOKEN="${GITHUB_PACKAGES_TOKEN:-}" \
    USE_BUNDLER="${USE_BUNDLER:-true}" \
    "$@" "${BASH_BIN}" "${SCRIPT}"
}

assert_contains() {
  local file="$1" needle="$2" msg="$3"
  if grep -Fq -- "${needle}" "${file}"; then
    PASS=$((PASS + 1))
  else
    echo "FAIL: ${msg} (expected '${needle}' in ${file})" >&2
    cat "${file}" >&2
    FAIL=$((FAIL + 1))
  fi
}

assert_not_contains() {
  local file="$1" needle="$2" msg="$3"
  if grep -Fq -- "${needle}" "${file}"; then
    echo "FAIL: ${msg} (unexpected '${needle}' in ${file})" >&2
    cat "${file}" >&2
    FAIL=$((FAIL + 1))
  else
    PASS=$((PASS + 1))
  fi
}

assert_eq() {
  local actual="$1" expected="$2" msg="$3"
  if [ "${actual}" = "${expected}" ]; then
    PASS=$((PASS + 1))
  else
    echo "FAIL: ${msg} (expected '${expected}', got '${actual}')" >&2
    FAIL=$((FAIL + 1))
  fi
}

expect_failure() {
  local case_dir="$1" msg="$2"
  shift 2
  set +e
  local output
  output="$(run_script "${case_dir}" "$@" 2>&1)"
  local rc=$?
  set -e
  if [ "${rc}" -ne 0 ]; then
    PASS=$((PASS + 1))
  else
    echo "FAIL: ${msg} (expected non-zero exit)" >&2
    FAIL=$((FAIL + 1))
  fi
  printf '%s\n' "${output}" > "${case_dir}/output"
}

file_permissions() {
  case "$(uname -s)" in
    Darwin) stat -f '%Lp' "$1" ;;
    *) stat -c '%a' "$1" ;;
  esac
}

# 1. Public flavors with bundler on Linux: apt-get used, bundle add called.
C="$(setup_env public-bundler)"
RUNNER_OS=Linux STUB_UNAME=Linux EXTRA_FLAVORS="iso ribose" USE_BUNDLER=true run_script "${C}"
assert_contains "${C}/log" "apt-get update -y" "Linux runs apt-get update"
assert_contains "${C}/log" "apt-get install -y gcc g++ ruby-dev" "Linux installs ruby-dev"
assert_contains "${C}/log" "bundle add metanorma-iso" "bundle add public iso"
assert_contains "${C}/log" "bundle add metanorma-ribose" "bundle add public ribose"
assert_not_contains "${C}/log" "gem install" "no gem install under bundler"
assert_not_contains "${C}/log" "CURL_CALLED" "no curl invocation"

# 2. Public flavor without bundler: gem install.
C="$(setup_env public-gem)"
RUNNER_OS=Linux STUB_UNAME=Linux EXTRA_FLAVORS="ribose" USE_BUNDLER=false run_script "${C}"
assert_contains "${C}/log" "gem install metanorma-ribose" "gem install public flavor"
assert_not_contains "${C}/log" "bundle add" "no bundle add when use-bundler false"

# 2b. Strict boolean: only literal "true" enables bundler.
C="$(setup_env strict-bool)"
RUNNER_OS=Linux STUB_UNAME=Linux EXTRA_FLAVORS="ribose" USE_BUNDLER=yes run_script "${C}"
assert_contains "${C}/log" "gem install metanorma-ribose" "non-literal true uses gem"
assert_not_contains "${C}/log" "bundle add" "non-literal true does not use bundler"

# 3. Private flavor without token fails clearly.
C="$(setup_env private-no-token)"
expect_failure "${C}" "private flavor without token fails" \
  EXTRA_FLAVORS="bsi" GITHUB_PACKAGES_TOKEN="" USE_BUNDLER=true
assert_contains "${C}/output" "require github-packages-token" "error mentions token"
assert_not_contains "${C}/log" "bundle add" "no install attempted without token"

# 4. Private flavor with token: token via env only, netrc 600, no URL token.
C="$(setup_env private-token)"
TOKEN="ghp_testtoken_abc123"
RUNNER_OS=Linux STUB_UNAME=Linux EXTRA_FLAVORS="bsi" GITHUB_PACKAGES_TOKEN="${TOKEN}" USE_BUNDLER=true run_script "${C}"
assert_contains "${C}/log" "bundle add metanorma-bsi --source https://rubygems.pkg.github.com/metanorma" "private flavor uses GitHub Packages source"
assert_not_contains "${C}/log" "${TOKEN}" "token never appears in command arguments"
assert_not_contains "${C}/log" "CURL_CALLED" "no curl invocation for private flavor"
assert_contains "${C}/log" "fontist repo setup metanorma https://github.com/metanorma/fontist-formulas-private" "fontist repo URL has no token"
assert_not_contains "${C}/log" "fontist repo setup metanorma https://x-access-token" "fontist repo uses no inline token"
assert_contains "${C}/log" "fontist update" "fontist update called"
assert_contains "${C}/log" "fontist repo update metanorma" "fontist repo update called"
assert_contains "${C}/github_env" "BUNDLE_RUBYGEMS__PKG__GITHUB__COM=x-access-token:${TOKEN}" "BUNDLE env exported to GITHUB_ENV"
assert_contains "${C}/github_env" "BUNDLE_GITHUB__COM=x-access-token:${TOKEN}" "BUNDLE_GITHUB__COM exported to GITHUB_ENV"

NETRC="${C}/home/.netrc"
assert_eq "$([ -f "${NETRC}" ] && echo yes || echo no)" "yes" "netrc created"
assert_contains "${NETRC}" "machine github.com" "netrc has github.com machine"
assert_contains "${NETRC}" "password ${TOKEN}" "netrc has token password"
if PERMS="$(file_permissions "${NETRC}")"; then
  assert_eq "${PERMS}" "600" "netrc permissions are 600"
else
  echo "FAIL: could not stat netrc" >&2
  FAIL=$((FAIL + 1))
fi

GEMRC="${C}/home/.gemrc"
assert_eq "$([ -f "${GEMRC}" ] && echo yes || echo no)" "yes" "gemrc created"
assert_contains "${GEMRC}" "https://rubygems.org/" "gemrc uses rubygems.org"
assert_not_contains "${GEMRC}" "pkg.github.com" "gemrc does not add GitHub Packages source"

BUNDLE_CFG="${C}/home/.bundle/config"
assert_eq "$([ -f "${BUNDLE_CFG}" ] && echo yes || echo no)" "yes" "bundle config created"
if BPERMS="$(file_permissions "${BUNDLE_CFG}")"; then
  assert_eq "${BPERMS}" "600" "bundle config permissions are 600"
fi

# 5. Windows fails clearly.
C="$(setup_env windows)"
expect_failure "${C}" "Windows fails clearly" RUNNER_OS=Windows EXTRA_FLAVORS=ribose
assert_contains "${C}/output" "Windows" "error mentions Windows"
assert_not_contains "${C}/log" "bundle add" "no install attempted on Windows"
assert_not_contains "${C}/log" "gem install" "no gem install on Windows"

# 6. Linux without apt-get/apk skips package installation.
C="$(setup_env linux-no-pkg-mgr)"
rm -f "${C}/stubs/apt-get" "${C}/stubs/apk"
RUNNER_OS=Linux STUB_UNAME=Linux EXTRA_FLAVORS="ribose" USE_BUNDLER=true run_script "${C}"
assert_contains "${C}/log" "bundle add metanorma-ribose" "flavor installed without package manager"
assert_not_contains "${C}/log" "apt-get" "no apt-get when unavailable"
assert_not_contains "${C}/log" "apk" "no apk when unavailable"

# 7. Linux with apk uses apk.
C="$(setup_env linux-apk)"
rm -f "${C}/stubs/apt-get"
RUNNER_OS=Linux STUB_UNAME=Linux EXTRA_FLAVORS="ribose" USE_BUNDLER=true run_script "${C}"
assert_contains "${C}/log" "apk add --no-cache build-base ruby-dev" "apk installs build deps"
assert_not_contains "${C}/log" "apt-get" "no apt-get on apk system"

# 8. macOS skips system package installation.
C="$(setup_env macos)"
RUNNER_OS=macOS STUB_UNAME=Darwin EXTRA_FLAVORS="ribose" USE_BUNDLER=true run_script "${C}"
assert_contains "${C}/log" "bundle add metanorma-ribose" "macOS installs flavor"
assert_not_contains "${C}/log" "apt-get" "macOS skips apt-get"
assert_not_contains "${C}/log" "apk" "macOS skips apk"

# 9. No flavors requested is a no-op.
C="$(setup_env no-flavors)"
RUNNER_OS=Linux STUB_UNAME=Linux EXTRA_FLAVORS="" USE_BUNDLER=true run_script "${C}"
assert_eq "$(wc -l < "${C}/log" | tr -d ' ')" "0" "no commands run without flavors"

# 10. Invalid flavor name rejected.
C="$(setup_env invalid-flavor)"
expect_failure "${C}" "invalid flavor rejected" EXTRA_FLAVORS="ribose;rm" USE_BUNDLER=true
assert_contains "${C}/output" "Invalid flavor name" "error mentions invalid flavor"

# 11. Script contains no unpinned remote fetch of metanorma/ci scripts.
if grep -Eq "curl|raw\.githubusercontent|metanorma/ci" "${SCRIPT}"; then
  echo "FAIL: script still fetches remote scripts" >&2
  FAIL=$((FAIL + 1))
else
  PASS=$((PASS + 1))
fi

echo "Passed: ${PASS}, Failed: ${FAIL}"
[ "${FAIL}" -eq 0 ]
