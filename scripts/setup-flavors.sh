#!/usr/bin/env bash
# Install extra Metanorma flavor gems.
#
# This script replaces the previous inline action that downloaded and sourced
# unpinned remote helper scripts and passed the GitHub Packages token on the
# command line. All inputs are passed through the environment:
#
#   EXTRA_FLAVORS          space-separated flavor names (e.g. "iso bsi")
#   GITHUB_PACKAGES_TOKEN  token with access to rubygems.pkg.github.com/metanorma
#   USE_BUNDLER            "true" to install with `bundle add`, otherwise `gem install`
#
# Supported platforms: Linux and macOS. Windows runners are rejected with a
# clear error (use actions-mn/setup@v1 with `extra-flavors` instead).

set -euo pipefail

EXTRA_FLAVORS="${EXTRA_FLAVORS:-}"
GITHUB_PACKAGES_TOKEN="${GITHUB_PACKAGES_TOKEN:-}"
USE_BUNDLER="${USE_BUNDLER:-true}"
RUNNER_OS="${RUNNER_OS:-$(uname -s 2>/dev/null || echo unknown)}"

GITHUB_PACKAGES_URL="https://rubygems.pkg.github.com/metanorma"
FONTIST_FORMULAS_REPO="https://github.com/metanorma/fontist-formulas-private"

die() {
  echo "::error::$1" >&2
  exit 1
}

info() {
  echo "$1"
}

# Reject Windows: the bash syntax and package managers used here are not
# available on Windows runners.
case "${RUNNER_OS}" in
  Windows|windows|MINGW*|MSYS*|CYGWIN*)
    die "setup-flavors does not support Windows runners. Use actions-mn/setup@v1 with 'extra-flavors' instead."
    ;;
esac
case "$(uname -s 2>/dev/null || echo unknown)" in
  MINGW*|MSYS*|CYGWIN*)
    die "setup-flavors does not support Windows runners. Use actions-mn/setup@v1 with 'extra-flavors' instead."
    ;;
esac

if [ -n "${GITHUB_PACKAGES_TOKEN}" ]; then
  echo "::add-mask::${GITHUB_PACKAGES_TOKEN}"
fi

run_privileged() {
  if [ "$(id -u)" = "0" ]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  else
    "$@"
  fi
}

# Install the Ruby toolchain on Linux. macOS runners already ship the Xcode
# command line tools and Ruby development headers with ruby/setup-ruby.
install_build_dependencies() {
  if [ "${RUNNER_OS}" = "Linux" ] || [ "${RUNNER_OS}" = "linux" ] || [ "$(uname -s)" = "Linux" ]; then
    if command -v apt-get >/dev/null 2>&1; then
      info "Installing build dependencies with apt-get..."
      run_privileged apt-get update -y
      run_privileged apt-get install -y gcc g++ ruby-dev
    elif command -v apk >/dev/null 2>&1; then
      info "Installing build dependencies with apk..."
      run_privileged apk add --no-cache build-base ruby-dev
    else
      info "No supported package manager (apt-get/apk) found; assuming Ruby build tools are already installed."
    fi
  else
    info "Skipping system build dependency installation on ${RUNNER_OS}."
  fi
}

is_private_flavor() {
  case "$1" in
    bsi|nist|plateau) return 0 ;;
    *) return 1 ;;
  esac
}

write_gemrc() {
  local gemrc="${GEM_HOME:-${HOME}}/.gemrc"
  if [ -f "${gemrc}" ]; then
    info "Overwriting ${gemrc}"
  fi
  # Do not register the GitHub Packages registry as a gem-level source:
  # private gems are resolved by Bundler through BUNDLE_* configuration.
  cat << 'EOF' > "${gemrc}"
---
:backtrace: false
:bulk_threshold: 1000
:sources:
- https://rubygems.org/
:update_sources: true
:verbose: true
EOF
}

configure_bundle_auth() {
  local token="${GITHUB_PACKAGES_TOKEN}"

  # Environment variables are inherited by Bundler in this step and made
  # available to later steps through GITHUB_ENV.
  export BUNDLE_RUBYGEMS__PKG__GITHUB__COM="x-access-token:${token}"
  export BUNDLE_GITHUB__COM="x-access-token:${token}"

  if [ -n "${GITHUB_ENV:-}" ]; then
    {
      echo "BUNDLE_RUBYGEMS__PKG__GITHUB__COM=x-access-token:${token}"
      echo "BUNDLE_GITHUB__COM=x-access-token:${token}"
    } >> "${GITHUB_ENV}"
  fi

  # Write Bundler configuration directly instead of passing the token as a
  # `bundle config` command-line argument.
  if command -v bundle >/dev/null 2>&1; then
    local cfgdir="${HOME}/.bundle"
    if [ -n "${BUNDLE_APP_CONFIG:-}" ] && [ -d "${BUNDLE_APP_CONFIG}" ]; then
      cfgdir="${BUNDLE_APP_CONFIG}"
    fi
    mkdir -p "${cfgdir}"
    (umask 077 && cat << EOF > "${cfgdir}/config"
---
BUNDLE_HTTPS://RUBYGEMS__PKG__GITHUB__COM/METANORMA/: "x-access-token:${token}"
BUNDLE_RUBYGEMS__PKG__GITHUB__COM: "x-access-token:${token}"
BUNDLE_GITHUB__COM: "x-access-token:${token}"
EOF
    )
    chmod 600 "${cfgdir}/config"
    info "Bundler configured for GitHub Packages"
  fi
}

configure_git_auth() {
  local netrc="${HOME}/.netrc"
  (umask 077 && cat << EOF > "${netrc}"
machine github.com
  login x-access-token
  password ${GITHUB_PACKAGES_TOKEN}
EOF
  )
  chmod 600 "${netrc}"
}

install_bsi_fontist() {
  if ! command -v fontist >/dev/null 2>&1; then
    gem install fontist
  fi
  fontist update
  # Credentials come from ~/.netrc, never from the repository URL.
  fontist repo setup metanorma "${FONTIST_FORMULAS_REPO}"
  fontist repo update metanorma
}

main() {
  if [ -z "${EXTRA_FLAVORS// /}" ]; then
    info "No extra flavors requested."
    return 0
  fi

  local use_bundler=false
  if [ "${USE_BUNDLER}" = "true" ]; then
    use_bundler=true
    command -v bundle >/dev/null 2>&1 || die "use-bundler is true but 'bundle' is not installed."
  else
    command -v gem >/dev/null 2>&1 || die "'gem' is not installed; cannot install flavors."
  fi

  local needs_token=false
  local flavor
  for flavor in ${EXTRA_FLAVORS}; do
    if ! [[ "${flavor}" =~ ^[A-Za-z0-9][A-Za-z0-9_-]*$ ]]; then
      die "Invalid flavor name: '${flavor}'"
    fi
    if is_private_flavor "${flavor}"; then
      needs_token=true
    fi
  done

  if [ "${needs_token}" = "true" ]; then
    [ -n "${GITHUB_PACKAGES_TOKEN}" ] || die "Private flavors (bsi, nist, plateau) require github-packages-token to be set."
  fi

  install_build_dependencies

  if [ -n "${GITHUB_PACKAGES_TOKEN}" ]; then
    write_gemrc
    configure_bundle_auth
    configure_git_auth
  fi

  for flavor in ${EXTRA_FLAVORS}; do
    local gem_name="metanorma-${flavor}"
    if [ "${use_bundler}" = "true" ]; then
      if is_private_flavor "${flavor}"; then
        bundle add "${gem_name}" --source "${GITHUB_PACKAGES_URL}"
      else
        bundle add "${gem_name}"
      fi
    else
      gem install "${gem_name}"
    fi

    if [ "${flavor}" = "bsi" ]; then
      install_bsi_fontist
    fi
  done
}

main "$@"
