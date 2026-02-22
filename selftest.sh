#!/bin/sh
set -e

# ── Self-test suite for gemini-installer.sh ───────────────────────────────
# Runs install / uninstall / force-reinstall / pipe-install rounds against
# a temporary INSTALL_DIR so it never touches the real /usr/local/bin.

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
INSTALLER="$SCRIPT_DIR/gemini-installer.sh"
TEST_DIR="$(mktemp -d)"
PASS=0
FAIL=0

# ── Guard: refuse to run if gemini wrapper is already installed ───────────
if command -v gemini >/dev/null 2>&1; then
  real_path=$(command -v gemini)
  case "$real_path" in
    */npx|*/bunx|*/node_modules/*) ;;
    *)
      printf "ERROR: 'gemini' is already installed at %s\n" "$real_path" >&2
      printf "Self-test refuses to run when gemini is in the PATH to avoid interference.\n" >&2
      printf "Remove or rename it, or adjust your PATH, then re-run.\n" >&2
      exit 1
      ;;
  esac
fi

# ── Runtime check ─────────────────────────────────────────────────────────
RUNTIME=""
if command -v bun >/dev/null 2>&1; then
  RUNTIME="bun"
elif command -v node >/dev/null 2>&1; then
  RUNTIME="node"
else
  printf "ERROR: Neither 'bun' nor 'node' is installed. Cannot run tests.\n" >&2
  exit 1
fi

# ── Colors ─────────────────────────────────────────────────────────────────
if [ -t 1 ]; then
  RED='\033[0;31m'; GREEN='\033[0;32m'; BOLD='\033[1m'; DIM='\033[2m'; NC='\033[0m'
else
  RED=''; GREEN=''; BOLD=''; DIM=''; NC=''
fi

cleanup() {
  rm -rf "$TEST_DIR"
}
trap cleanup EXIT

pass() { PASS=$((PASS + 1)); printf "${GREEN}  PASS${NC}  %s\n" "$1"; }
fail() { FAIL=$((FAIL + 1)); printf "${RED}  FAIL${NC}  %s\n" "$1"; }

run_installer() {
  INSTALL_DIR="$TEST_DIR" "$INSTALLER" "$@"
}

assert_file_exists() {
  [ -f "$1" ] && return 0
  return 1
}

assert_file_missing() {
  [ ! -f "$1" ] && return 0
  return 1
}

# ── Separator ──────────────────────────────────────────────────────────────
section() {
  printf "\n${BOLD}── %s ──${NC}\n" "$1"
}

# ═══════════════════════════════════════════════════════════════════════════
section "1. --help output"

output=$(run_installer --help 2>&1)

if printf '%s' "$output" | grep -q "gemini-installer.sh"; then
  pass "Usage line shows correct script name"
else
  fail "Usage line missing script name"
fi

if printf '%s' "$output" | grep -q "install.*Install or update"; then
  pass "Help lists install command"
else
  fail "Help missing install command"
fi

if printf '%s' "$output" | grep -q "uninstall.*Remove"; then
  pass "Help lists uninstall command"
else
  fail "Help missing uninstall command"
fi

if printf '%s' "$output" | grep -q "update-wrapper"; then
  pass "Help lists update-wrapper command"
else
  fail "Help missing update-wrapper command"
fi

if printf '%s' "$output" | grep -q "INSTALL_DIR"; then
  pass "Help documents INSTALL_DIR env var"
else
  fail "Help missing INSTALL_DIR documentation"
fi

if printf '%s' "$output" | grep -q "GEMINI_RUNTIME"; then
  pass "Help documents GEMINI_RUNTIME env var"
else
  fail "Help missing GEMINI_RUNTIME documentation"
fi

# ═══════════════════════════════════════════════════════════════════════════
section "2. Fresh install (--yes)"

run_installer install --yes

if assert_file_exists "$TEST_DIR/gemini-real.js"; then
  pass "gemini-real.js installed"
else
  fail "gemini-real.js missing after install"
fi

if assert_file_exists "$TEST_DIR/gemini"; then
  pass "gemini wrapper installed"
else
  fail "gemini wrapper missing after install"
fi

if [ -s "$TEST_DIR/gemini-real.js" ]; then
  pass "gemini-real.js is non-empty"
else
  fail "gemini-real.js is empty"
fi

if [ -x "$TEST_DIR/gemini" ]; then
  pass "gemini wrapper is executable"
else
  fail "gemini wrapper is not executable"
fi

version=$("$RUNTIME" "$TEST_DIR/gemini-real.js" --version 2>/dev/null | awk '{print $NF}')
if [ -n "$version" ]; then
  pass "gemini-real.js reports version: $version"
else
  fail "gemini-real.js --version returned nothing"
fi

if head -1 "$TEST_DIR/gemini" | grep -q '^#!/bin/sh'; then
  pass "Wrapper starts with #!/bin/sh shebang"
else
  fail "Wrapper has wrong or missing shebang"
fi

# ═══════════════════════════════════════════════════════════════════════════
section "3. Already up to date (no --force)"

output=$(run_installer install --yes 2>&1)

if printf '%s' "$output" | grep -q "Already up to date"; then
  pass "Short-circuits when already up to date"
else
  fail "Did not detect existing up-to-date install"
fi

# ═══════════════════════════════════════════════════════════════════════════
section "4. Force reinstall (--force --yes)"

output=$(run_installer install --force --yes 2>&1)

if printf '%s' "$output" | grep -q "Re-install"; then
  pass "Shows 'Re-install' action with --force"
else
  fail "Missing 'Re-install' in --force output"
fi

if printf '%s' "$output" | grep -qi "re-installing because --force"; then
  pass "Explains --force reason"
else
  fail "Missing --force explanation"
fi

if assert_file_exists "$TEST_DIR/gemini-real.js"; then
  pass "gemini-real.js still present after force reinstall"
else
  fail "gemini-real.js missing after force reinstall"
fi

# ═══════════════════════════════════════════════════════════════════════════
section "5. Wrapper passthrough to gemini-real.js"

wrapper_ver=$("$TEST_DIR/gemini" --version 2>&1 || true)
real_ver=$("$RUNTIME" "$TEST_DIR/gemini-real.js" --version 2>&1)

if [ -n "$wrapper_ver" ] && [ "$wrapper_ver" = "$real_ver" ]; then
  pass "gemini --version matches gemini-real.js --version ($real_ver)"
else
  fail "gemini --version ('$wrapper_ver') != gemini-real.js --version ('$real_ver')"
fi

wrapper_help=$("$TEST_DIR/gemini" --help 2>&1 || true)

if printf '%s' "$wrapper_help" | grep -qi "gemini"; then
  pass "gemini --help returns real CLI help"
else
  fail "gemini --help did not return real CLI help"
fi

if ! printf '%s' "$wrapper_help" | grep -q "update-wrapper"; then
  pass "Wrapper passthrough does not show installer usage"
else
  fail "Wrapper passthrough leaks installer usage"
fi

# ═══════════════════════════════════════════════════════════════════════════
section "6. Uninstall (--yes)"

run_installer uninstall --yes

if assert_file_missing "$TEST_DIR/gemini-real.js"; then
  pass "gemini-real.js removed"
else
  fail "gemini-real.js still present after uninstall"
fi

if assert_file_missing "$TEST_DIR/gemini"; then
  pass "gemini wrapper removed"
else
  fail "gemini wrapper still present after uninstall"
fi

# ═══════════════════════════════════════════════════════════════════════════
section "7. Uninstall when not installed"

output=$(run_installer uninstall --yes 2>&1)

if printf '%s' "$output" | grep -q "does not appear to be installed"; then
  pass "Warns when nothing to uninstall"
else
  fail "Missing 'not installed' warning"
fi

# ═══════════════════════════════════════════════════════════════════════════
section "8. Pipe install (cat | sh)"

WRAPPER_RAW_URL="file://$INSTALLER" \
  cat "$INSTALLER" | INSTALL_DIR="$TEST_DIR" WRAPPER_RAW_URL="file://$INSTALLER" sh

if assert_file_exists "$TEST_DIR/gemini-real.js"; then
  pass "gemini-real.js installed via pipe"
else
  fail "gemini-real.js missing after pipe install"
fi

if assert_file_exists "$TEST_DIR/gemini"; then
  pass "gemini wrapper installed via pipe"
else
  fail "gemini wrapper missing after pipe install"
fi

if head -1 "$TEST_DIR/gemini" | grep -q '^#!/bin/sh'; then
  pass "Pipe-installed wrapper has valid shebang"
else
  fail "Pipe-installed wrapper has wrong shebang"
fi

if [ -r "$TEST_DIR/gemini" ] && [ -x "$TEST_DIR/gemini" ]; then
  perms=$(stat -c '%a' "$TEST_DIR/gemini" 2>/dev/null || stat -f '%Lp' "$TEST_DIR/gemini" 2>/dev/null)
  pass "Wrapper is readable+executable by current user (mode $perms)"
else
  fail "Wrapper is not readable+executable by current user"
fi

# cleanup from pipe test
run_installer uninstall --yes >/dev/null 2>&1 || true

# ═══════════════════════════════════════════════════════════════════════════
section "9. Bad arguments"

if ! run_installer --bogus 2>/dev/null; then
  pass "Rejects unknown flag"
else
  fail "Accepted unknown flag without error"
fi

# ═══════════════════════════════════════════════════════════════════════════
printf "\n${BOLD}════════════════════════════════════════${NC}\n"
TOTAL=$((PASS + FAIL))
printf "${BOLD}Results:${NC} %s/%s passed" "$PASS" "$TOTAL"
if [ "$FAIL" -gt 0 ]; then
  printf ", ${RED}%s failed${NC}\n" "$FAIL"
  exit 1
else
  printf " ${GREEN}— all clear${NC}\n"
fi
