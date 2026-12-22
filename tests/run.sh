#!/usr/bin/env bash
# Tests for wp-clone, using a fake `ddev` and real git repos in a temp folder.
# Needs only bash, git and jq: no DDEV, Docker or network.
#
#   ./tests/run.sh                     run everything
#   ./tests/run.sh retry               run tests whose name contains "retry"
#   WP_CLONE=/path/to/copy ./tests/run.sh   test another copy of the script
#
# These cover wp-clone's own logic. They can't show how the real DDEV reacts.
set -uo pipefail

TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
WP_CLONE="$(realpath "${WP_CLONE:-$TESTS_DIR/../wp-clone}")"
FILTER="${1:-}"

# --------------------------------------------------------
# Safety: never reach the real ddev, Docker or your git/DDEV settings
# --------------------------------------------------------

for var in $(compgen -e); do
  case "$var" in DDEV_*|GIT_*|STUB_*) unset "$var" ;; esac
done

ROOT="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf -- "$ROOT"' EXIT

export HOME="$ROOT/home"
export DOCKER_HOST="unix:///nonexistent/wp-clone-tests.sock"
export PATH="$TESTS_DIR/stub:$PATH"
export GIT_CONFIG_NOSYSTEM=1
export GIT_CONFIG_GLOBAL="$ROOT/gitconfig"
mkdir -p "$HOME"

if [ "$(command -v ddev)" != "$TESTS_DIR/stub/ddev" ] ||
   [ "$(ddev --is-wp-clone-stub 2>/dev/null)" != "wp-clone-test-stub" ]; then
  echo "Refusing to run: 'ddev' is not the test stub ($TESTS_DIR/stub/ddev)." >&2
  exit 2
fi

git config --global user.name "wp-clone tests"
git config --global user.email "tests@example.invalid"
git config --global init.defaultBranch main
# Off, so the upstream tests prove wp-clone sets tracking itself instead of
# relying on this git default.
git config --global branch.autoSetupMerge false

# --------------------------------------------------------
# Fixture: a source project 'src' with a local bare origin
# --------------------------------------------------------

FEATURE="claude/feature/x"

setup() {
  T="$ROOT/$1"
  SITES="$T/sites"
  SRC="$SITES/src"
  ORIGIN="$T/origin.git"
  HOME="$T/home"
  export STUB_DIR="$T/stub"
  mkdir -p "$HOME" "$STUB_DIR" "$SRC/.ddev/traefik" "$SRC/wp-content/uploads"

  printf 'type: wordpress\ndocroot: ""\n' > "$SRC/.ddev/config.yaml"
  printf '%s\n' /ddev-temp/ /wp-config-ddev.php /.ddev/traefik/ /wp-content/uploads/ > "$SRC/.gitignore"
  echo "<?php // tracked" > "$SRC/wp-content/tracked.php"
  # Gitignored, like most of a real site
  echo "photo" > "$SRC/wp-content/uploads/photo.jpg"
  echo "<?php // old" > "$SRC/wp-config-ddev.php"
  echo "old" > "$SRC/.ddev/traefik/src.yaml"

  git init -q --bare "$ORIGIN"
  git -C "$SRC" init -q
  git -C "$SRC" add .
  git -C "$SRC" commit -qm "Initial"
  git -C "$SRC" remote add origin "$ORIGIN"
  git -C "$SRC" push -q origin main "main:$FEATURE"

  set_projects running
  : > "$STUB_DIR/calls.log"

  STDIN="" CWD="$SRC" PROJECT_ENV=(DDEV_PROJECT=src "DDEV_APPROOT=$SRC")
  BEFORE="$(site_dirs)"
}

# set_projects <status of src>: same shape as `ddev list --json-output` (v1.25.6)
set_projects() {
  cat > "$STUB_DIR/list.json" <<JSON
{"level":"info","msg":"","raw":[{"approot":"$SRC","name":"src","status":"$1","status_desc":"$1","type":"wordpress"},{"approot":"/nonexistent/taken","name":"taken","status":"stopped","status_desc":"stopped","type":"wordpress"}],"time":"2026-01-01T00:00:00Z"}
JSON
}

outside_project() { CWD="$T"; PROJECT_ENV=(); }

# Run wp-clone with $STDIN as input, from $CWD. Sets RC and OUT (stdout + stderr).
clone() {
  RC=0
  (cd "$CWD" && printf '%b' "$STDIN" | env ${PROJECT_ENV[@]+"${PROJECT_ENV[@]}"} "$WP_CLONE" "$@") > "$T/out" 2>&1 || RC=$?
  OUT="$(cat "$T/out")"
}

# --------------------------------------------------------
# Assertions (each one exits the test on failure)
# --------------------------------------------------------

fail() {
  echo "FAILED: $*"
  echo "--- wp-clone exit code: ${RC:-not run}, output:"
  cat "$T/out" 2>/dev/null
  echo "--- ddev calls:"
  cat "$STUB_DIR/calls.log"
  exit 1
}

eq()       { [ "$2" = "$3" ] || fail "$1: expected '$3', got '$2'"; }
rc()       { eq "exit code" "$RC" "$1"; }
says()     { [[ "$OUT" == *"$1"* ]] || fail "output should contain: $1"; }
not_says() { [[ "$OUT" != *"$1"* ]] || fail "output should not contain: $1"; }
exists()   { [ -e "$1" ] || fail "should exist: $1"; }
missing()  { [ ! -e "$1" ] || fail "should not exist: $1"; }
branch_of() { git -C "$1" symbolic-ref --short HEAD; }

# calls <text>: how many logged calls ("cwd|arguments") contain the text
calls() { grep -cF -- "$1" "$STUB_DIR/calls.log" || true; }

site_dirs() { find "$SITES" "$HOME" -maxdepth 2 | sort; }

# Everything about the source that a clone must not change
source_state() {
  git -C "$SRC" symbolic-ref HEAD
  git -C "$SRC" for-each-ref refs/heads
  git -C "$SRC" status --porcelain --ignored
  (cd "$SRC" && find . -path ./.git -prune -o -type f -exec cksum {} + | sort -k3)
}

cloned_to() {
  rc 0
  says "Clone Complete"
  exists "$1/wp-content/tracked.php"
  eq "imports into $1" "$(calls "$1|import-db")" 1
}

# The run stopped early: nothing exported, nothing created
refused() {
  rc 1
  says "$1"
  nothing_done
}

nothing_done() {
  eq "export-db calls" "$(calls "|export-db")" 0
  eq "files under sites/ and home/" "$(site_dirs)" "$BEFORE"
}

# --------------------------------------------------------
# A normal clone
# --------------------------------------------------------

test_clone_ddev_calls_in_order() {
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  local new="$SITES/new" flags="--all-tables --precise --skip-columns=guid"
  # Paths of the dump are left out on purpose: only its content matters (below)
  eq "ddev calls" "$(grep -v '|list ' "$STUB_DIR/calls.log" | sed 's/ --file=.*//')" \
"$SRC|wp core is-installed
$SRC|export-db
$new|start
$new|import-db
$new|wp search-replace https://src.ddev.site https://new.ddev.site $flags
$new|wp search-replace http://src.ddev.site http://new.ddev.site $flags"
}

test_clone_imports_the_source_dump() {
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  eq "imported dump" "$(cat "$STUB_DIR/imported")" "dump of $SRC"
}

test_clone_destination_contents() {
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  eq "branch" "$(branch_of "$SITES/new")" new
  eq "origin" "$(git -C "$SITES/new" remote get-url origin)" "$ORIGIN"
  eq "git status" "$(git -C "$SITES/new" status --porcelain)" ""
  exists "$SITES/new/wp-content/uploads/photo.jpg"
  cmp -s "$SRC/.ddev/config.yaml" "$SITES/new/.ddev/config.yaml" || fail "config.yaml changed"
  missing "$SITES/new/wp-config-ddev.php"
  missing "$SITES/new/.ddev/traefik"
}

test_clone_leaves_no_dump() {
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  eq "dumps left" "$(find "$T" -name '*.sql*' -o -name ddev-temp)" ""
}

test_clone_leaves_source_unchanged() {
  local before
  before="$(source_state)"
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  eq "source state" "$(source_state)" "$before"
}

# --------------------------------------------------------
# Run
# --------------------------------------------------------

passed=0
failed=0
for test in $(compgen -A function test_ | sort); do
  [[ "$test" == *"$FILTER"* ]] || continue
  # A plain statement, not `if (...)`, so that set -e works inside the test
  (set -e; setup "$test"; "$test") > "$ROOT/log" 2>&1
  status=$?
  if [ "$status" -eq 0 ]; then
    passed=$((passed + 1))
    echo "ok    $test"
  else
    failed=$((failed + 1))
    echo "FAIL  $test"
    sed 's/^/      /' "$ROOT/log"
  fi
done

echo
echo "$passed passed, $failed failed"
[ "$failed" -eq 0 ] && [ "$passed" -gt 0 ]
