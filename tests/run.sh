#!/usr/bin/env bash
# Tests for wp-clone, using a fake `ddev` and real git repos in a temp folder.
# Needs only bash, git, jq and perl: no DDEV, Docker or network.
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
  # Inside $T, so the leftover checks also see temp files
  export TMPDIR="$T/tmp"
  mkdir -p "$HOME" "$TMPDIR" "$STUB_DIR" "$SRC/.ddev/traefik" "$SRC/wp-content/uploads"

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

# Like clone, but in its own process group, so that STUB_SIGNAL hits wp-clone
# and not the tests. perl restores the default Ctrl-C behavior, which is off when
# the tests themselves run in the background; bash can't turn it back on.
clone_in_own_group() {
  RC=0
  set -m
  (cd "$CWD" && env ${PROJECT_ENV[@]+"${PROJECT_ENV[@]}"} \
    perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV or die $!' "$WP_CLONE" "$@") < /dev/null > "$T/out" 2>&1 &
  wait $! || RC=$?
  set +m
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

no_dump_left() {
  eq "dumps left" "$(find "$T" -name '*.sql*' -o -name ddev-temp -o -path "$TMPDIR/*")" ""
}

# start_over_help <none|files|project>: which clean-up commands were printed
# for the clone $2
start_over_help() {
  if [ "$1" = none ]; then
    not_says "To start over"
    not_says "rm -rf"
    not_says "ddev delete"
    return
  fi
  says "To start over"
  says "  rm -rf -- $2"
  if [ "$1" = project ]; then
    says "  ddev delete -Oy $(basename "$2")"
  else
    not_says "ddev delete"
  fi
}

cloned_to() {
  rc 0
  start_over_help none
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
  start_over_help none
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
  no_dump_left
}

test_clone_keeps_the_dump_out_of_both_projects() {
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  eq "exports to the temp folder" "$(calls "|export-db --file=$TMPDIR/")" 1
  eq "imports from the temp folder" "$(calls "|import-db --file=$TMPDIR/")" 1
}

test_clone_leaves_existing_ddev_temp_alone() {
  # Could be another clone's dump, or something that isn't ours at all
  mkdir "$SRC/ddev-temp"
  echo "someone else's" > "$SRC/ddev-temp/other_clone_db.sql.gz"
  local before
  before="$(source_state)"
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  eq "source state" "$(source_state)" "$before"
}

test_clone_leaves_source_unchanged() {
  local before
  before="$(source_state)"
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
  eq "source state" "$(source_state)" "$before"
}

# --------------------------------------------------------
# Modes: where the clone goes
# --------------------------------------------------------

test_mode_name_only() {
  STDIN="y\n" clone new
  cloned_to "$SITES/new"
}

test_mode_absolute_path_creates_missing_parent() {
  STDIN="y\n" clone "$SITES/deep/er/new"
  cloned_to "$SITES/deep/er/new"
  eq "branch" "$(branch_of "$SITES/deep/er/new")" new
}

test_mode_tilde_path() {
  # shellcheck disable=SC2088 # a literal ~, which wp-clone expands itself
  STDIN="y\n" clone "~/new"
  cloned_to "$HOME/new"
}

test_mode_relative_path() {
  STDIN="y\n" clone ../new
  cloned_to "$SITES/new"
}

test_mode_two_arg_name_goes_next_to_source() {
  outside_project
  STDIN="y\n" clone src new
  cloned_to "$SITES/new"
}

test_mode_two_arg_path() {
  outside_project
  STDIN="y\n" clone src "$HOME/new"
  cloned_to "$HOME/new"
}

test_mode_interactive_same_parent() {
  STDIN="new\n1\ny\n" clone
  cloned_to "$SITES/new"
}

test_mode_interactive_custom_parent() {
  STDIN="new\n2\n~/custom\ny\n" clone
  cloned_to "$HOME/custom/new"
}

test_mode_interactive_quit_at_each_prompt() {
  local input
  for input in "q\n" "new\nq\n" "new\n2\nq\n"; do
    STDIN="$input" clone
    rc 0
    says "Aborted."
    nothing_done
  done
}

test_mode_decline_confirmation() {
  STDIN="n\n" clone new
  rc 0
  says "Aborted."
  nothing_done
}

test_mode_retry_after_name_taken() {
  STDIN="new\ny\n" clone taken
  says "A DDEV project named 'taken' already exists"
  cloned_to "$SITES/new"
}

test_mode_retry_keeps_the_chosen_parent() {
  STDIN="taken\n2\n~/custom\nnew\ny\n" clone
  cloned_to "$HOME/custom/new"
}

test_mode_retry_quit_at_second_prompt() {
  STDIN="taken\nq\n" clone taken
  rc 0
  says "Aborted."
  nothing_done
}

# --------------------------------------------------------
# Options
# --------------------------------------------------------

test_option_help() {
  local flag
  for flag in --help -h; do
    outside_project
    clone "$flag"
    rc 0
    says "Usage:"
    says "--branch <name>"
    eq "ddev calls" "$(cat "$STUB_DIR/calls.log")" ""
  done
}

test_option_unknown() {
  clone --bogus new
  refused "Unknown option: --bogus"
}

test_option_branch_needs_a_value() {
  clone new --branch
  refused "--branch requires a branch name"
  clone --branch= new
  refused "--branch requires a branch name"
  clone --branch -y new
  refused "--branch requires a branch name"
}

test_option_after_positionals() {
  outside_project
  clone src new --branch "$FEATURE" -y
  cloned_to "$SITES/new"
  eq "branch" "$(branch_of "$SITES/new")" "$FEATURE"
}

test_option_between_positionals() {
  outside_project
  clone src --yes new
  cloned_to "$SITES/new"
}

test_option_branch_equals_form() {
  clone -y "--branch=$FEATURE" new
  cloned_to "$SITES/new"
  eq "branch" "$(branch_of "$SITES/new")" "$FEATURE"
}

test_option_double_dash_ends_options() {
  clone -y -- new
  cloned_to "$SITES/new"
  clone -y -- --bogus extra more
  rc 1
  says "Too many arguments"
}

test_option_too_many_arguments() {
  clone a b c
  refused "Too many arguments"
}

# --------------------------------------------------------
# Refusals: stop before exporting or creating anything
# --------------------------------------------------------

test_refuse_destination_exists() {
  mkdir "$SITES/there"
  BEFORE="$(site_dirs)"
  clone -y there
  refused "Destination path already exists: $SITES/there"
  outside_project
  clone src there
  refused "Destination path already exists: $SITES/there"
}

test_refuse_name_taken() {
  clone -y taken
  refused "A DDEV project named 'taken' already exists"
  outside_project
  clone src taken
  refused "A DDEV project named 'taken' already exists"
}

test_refuse_same_name_as_source() {
  clone -y "$HOME/src"
  refused "matches current DDEV project name"
  outside_project
  clone src "$HOME/src"
  refused "matches source DDEV project name"
}

test_refuse_unknown_source() {
  outside_project
  clone nosuch new
  refused "DDEV project 'nosuch' not found"
}

test_refuse_not_wordpress() {
  echo "type: drupal" > "$SRC/.ddev/config.yaml"
  clone -y new
  refused "is not WordPress (type: drupal)"
}

test_refuse_outside_a_project() {
  outside_project
  clone new
  refused "must be run from within a DDEV project"
}

test_refuse_modified_source() {
  echo "edit" >> "$SRC/wp-content/tracked.php"
  clone -y new
  refused "uncommitted changes"
  says "wp-content/tracked.php"
}

test_refuse_untracked_file_in_source() {
  echo "new" > "$SRC/wp-content/untracked.php"
  clone -y new
  refused "uncommitted changes"
  says "wp-content/untracked.php"
}

test_refuse_ddev_temp_that_git_does_not_ignore() {
  # Could hold a database dump from an earlier version of wp-clone
  sed -i.bak '/ddev-temp/d' "$SRC/.gitignore" && rm "$SRC/.gitignore.bak"
  git -C "$SRC" commit -qam "Stop ignoring ddev-temp"
  mkdir "$SRC/ddev-temp"
  echo "leftover" > "$SRC/ddev-temp/other.txt"
  BEFORE="$(site_dirs)"
  clone -y new
  refused "uncommitted changes"
  says "ddev-temp/"
}

# --------------------------------------------------------
# Sources that must be allowed
# --------------------------------------------------------

test_allow_source_without_git() {
  rm -rf -- "$SRC/.git"
  clone -y new
  cloned_to "$SITES/new"
  missing "$SITES/new/.git"
}

# --------------------------------------------------------
# --branch and -y: what the to-wip skill relies on
# --------------------------------------------------------

test_branch_unattended_clone() {
  # The exact call: ddev wp-clone -y --branch <branch> <absolute path>
  clone -y --branch "$FEATURE" "$SITES/wip/src-x"
  cloned_to "$SITES/wip/src-x"
  eq "branch" "$(branch_of "$SITES/wip/src-x")" "$FEATURE"
  eq "upstream" "$(git -C "$SITES/wip/src-x" rev-parse --abbrev-ref "$FEATURE@{upstream}")" "origin/$FEATURE"
}

test_branch_uses_origin_not_a_stale_local_copy() {
  git -C "$SRC" branch "$FEATURE" main
  # Someone else pushes to the branch
  git clone -q --branch "$FEATURE" "$ORIGIN" "$T/other"
  git -C "$T/other" commit -q --allow-empty -m "Newer"
  git -C "$T/other" push -q origin "$FEATURE"

  local before
  before="$(source_state)"
  clone -y --branch "$FEATURE" new
  cloned_to "$SITES/new"
  eq "commit" "$(git -C "$SITES/new" rev-parse HEAD)" "$(git -C "$T/other" rev-parse HEAD)"
  eq "source state" "$(source_state)" "$before"
}

test_branch_not_on_origin() {
  git -C "$SRC" branch local-only
  clone -y --branch local-only new
  refused "Branch 'local-only' is not on origin"
}

test_branch_origin_unreachable() {
  git -C "$SRC" remote set-url origin "$T/gone.git"
  clone -y --branch "$FEATURE" new
  refused "Couldn't reach origin"
}

test_branch_needs_git_and_origin() {
  git -C "$SRC" remote remove origin
  clone -y --branch "$FEATURE" new
  refused "needs an 'origin' remote"
  rm -rf -- "$SRC/.git"
  BEFORE="$(site_dirs)"
  clone -y --branch "$FEATURE" new
  refused "needs the source project to be a git repository"
}

test_yes_needs_a_destination() {
  # Input that would complete interactive mode, to prove -y never reads it
  STDIN="new\n1\ny\n" clone -y
  refused "A destination is required with -y"
}

test_yes_never_asks_for_another_name() {
  STDIN="new\ny\n" clone -y taken
  refused "A DDEV project named 'taken' already exists"
}

# --------------------------------------------------------
# Starting the source, and failures partway through
# --------------------------------------------------------

test_source_started_only_when_not_running() {
  clone -y one
  cloned_to "$SITES/one"
  eq "starts of a running source" "$(calls "$SRC|start")" 0

  local status expected=0
  for status in stopped paused; do
    set_projects "$status"
    clone -y "from-$status"
    cloned_to "$SITES/from-$status"
    expected=$((expected + 1))
    eq "starts of the source" "$(calls "$SRC|start")" "$expected"
  done
}

test_failure_is_reported() {
  local step expected before name
  before="$(source_state)"
  for step in "wp core is-installed" start export-db import-db "wp search-replace https" "wp search-replace http:"; do
    export STUB_FAIL="$step"
    name="new-$(calls "|list")"
    clone -y "$name"
    # The fake ddev's own exit code, except where wp-clone reports the error itself
    expected=42
    [ "$step" != "wp core is-installed" ] || expected=1
    eq "exit code when '$step' fails" "$RC" "$expected"
    not_says "Clone Complete"
    eq "ddev call after the failed '$step'" "$(tail -1 "$STUB_DIR/calls.log" | cut -d'|' -f2 | grep -cF -- "$step")" 1
    no_dump_left
    eq "source state after '$step' fails" "$(source_state)" "$before"
    case "$step" in
      "wp core is-installed"|export-db) start_over_help none ;;
      *)                                start_over_help project "$SITES/$name" ;;
    esac
  done
}

test_failure_copying() {
  if [ "$(id -u)" -eq 0 ]; then
    echo "skipped: root can read every file"
    return
  fi
  chmod 000 "$SRC/wp-content/uploads/photo.jpg"
  clone -y new
  rc 1
  eq "starts of the clone" "$(calls "$SITES/new|start")" 0
  no_dump_left
  start_over_help files "$SITES/new"
}

test_failure_destination_appears_meanwhile() {
  export STUB_EXPORT_CREATES="$SITES/new"
  clone -y new
  rc 1
  eq "files in the other folder" "$(ls -A "$SITES/new")" "theirs.txt"
  no_dump_left
  start_over_help none
}

test_failure_help_quotes_the_path() {
  STUB_FAIL=start clone -y "$SITES/my sites/new"
  start_over_help project "$SITES/my\\ sites/new"
}

test_failure_help_shows_an_absolute_path() {
  STUB_FAIL=start clone -y ../deep/er/new
  start_over_help project "$SITES/deep/er/new"
}

test_failure_then_start_over() {
  STUB_FAIL=import-db clone -y new
  clone -y new
  rc 1
  says "Destination path already exists"

  STUB_FAIL=import-db clone -y other
  local command
  command="$(grep '^  rm -rf' "$T/out")"
  eq "command" "$command" "  rm -rf -- $SITES/other"
  bash -c "$command"
  missing "$SITES/other"
  : > "$STUB_DIR/calls.log"
  clone -y other
  cloned_to "$SITES/other"
}

test_interrupt_cleans_up() {
  local step before sig name
  before="$(source_state)"
  for step in export-db start import-db "wp search-replace https"; do
    export STUB_FAIL="$step"
    for sig in INT TERM; do
      name="new-$(calls "|list")"
      STUB_SIGNAL="$sig" clone_in_own_group -y "$name"
      if [ "$sig" = INT ]; then rc 130; else rc 143; fi
      no_dump_left
      eq "source state after $sig during '$step'" "$(source_state)" "$before"
      if [ "$step" = export-db ]; then
        start_over_help none
      else
        start_over_help project "$SITES/$name"
      fi
    done
  done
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
