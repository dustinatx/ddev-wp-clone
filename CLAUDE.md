# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This repository contains a DDEV global custom command for cloning WordPress projects:

**`wp-clone`** - DDEV custom command that clones the current WordPress project (or a named source project) to a new location, including all files, database, and configuration with automatic URL search-replace.

## Core Functionality

The script performs these operations:
1. Validates source and destination, and refuses a source whose git working tree has uncommitted or untracked changes
2. Exports database from source project to a private temp folder outside both projects
3. Copies all files (including `.ddev` config) to destination
4. Switches the destination to a new git branch (named after the destination project), if it's a git repo. With `--branch <name>`, checks out that existing branch from `origin` instead
5. Verifies destination's `config.yaml` and warns if it still has a leftover `name:` line
6. Starts the new DDEV project and imports the database
7. Runs `wp search-replace` to update URLs (both HTTP and HTTPS)
8. Deletes the database dump (also on failure or Ctrl-C)

## Installation

The `wp-clone` script is designed as a DDEV global host command. To install:

```bash
ln -s /path/to/this/repo/wp-clone ~/.ddev/commands/host/wp-clone
```

## Usage

**Four usage modes:**

1. **Interactive mode** (no arguments):
```bash
ddev wp-clone
```
Prompts for project name and location (same parent directory or custom path).

2. **Name only** (creates in same parent directory as current project):
```bash
ddev wp-clone new-project
```

3. **Full path**:
```bash
ddev wp-clone ~/dev/sites/new-project
ddev wp-clone ../sibling-project
```

4. **Two-argument global mode** (run from any directory):
```bash
ddev wp-clone source_project new_project
ddev wp-clone source_project ~/dev/sites/new-project
```
Uses the named source DDEV project regardless of current directory.

**Options** (parsed first, anywhere on the command line; the remaining positional arguments are put back into `"$@"` so the mode logic is unchanged):
- `--branch <name>` / `--branch=<name>`: check out `<name>` from `origin` in the clone instead of creating a new branch
- `-y` / `--yes`: skip the confirmation prompt; never prompts (destination required, validation errors exit instead of re-prompting)
- `-h` / `--help`
- Any other `-*` argument is an error

**Behavior:**
- Interactive/one-arg modes require running inside the source DDEV project; two-arg mode can run globally
- Uses current project as source in legacy modes (via `$DDEV_PROJECT` and `$DDEV_APPROOT`); two-arg mode resolves source via `ddev list --json-output`
- Automatically starts source project if not running
- Shows confirmation summary before proceeding
- DDEV project name is derived from destination path basename
- Validates WordPress installation (requires wp-cli)

## Key Technical Details

**DDEV Configuration**:
- Uses `$DDEV_PROJECT` and `$DDEV_APPROOT` for source in in-project modes; uses `ddev list --json-output` + `jq` for two-arg mode
- Validates WordPress project type from `.ddev/config.yaml` using `awk '/^type:/{print $2; exit}'`
- Does NOT rewrite `name:` in destination config. Project configs are expected to omit `name:` so DDEV derives it from the directory name (which always matches `$DEST_NAME` — see Path Resolution above), keeping `config.yaml` byte-identical to the committed source and avoiding a git diff on every clone. If the copied config still has a `name:` line, the script warns via stderr instead of silently rewriting it, since that would leave `config.yaml` correct-looking but out of sync with git history.
- Removes `.ddev/.imported-database` marker to allow fresh import

**Git Handling**:
- The copy includes `.git`, so the destination starts as a full copy of the source repo (same history, same `origin` remote) checked out on whatever branch the source had checked out
- Refuses to run if `git -C "$SRC_DIR" status --porcelain -- . ':(exclude)ddev-temp'` prints anything, since uncommitted work would end up in two places. Gitignored files don't count
- Immediately runs `git checkout -B "$DEST_NAME"` in the destination (only if `$DEST_PATH/.git` exists) to move off that branch, preventing accidental commits/pushes to the source's branch (e.g. `main`) from inside the clone
- With `--branch`: before the confirmation prompt, `git ls-remote --exit-code --heads origin` checks the branch exists (exit 2 = not on origin, other = can't reach origin). After confirming, it's fetched into the *source* repo's `origin/<name>` ref (forced refspec), so the copied `.git` already has it and the clone runs `git checkout -B "$BRANCH" --track "origin/$BRANCH"` with no network access
- The `origin` remote is left untouched, so pushing the new branch back to the real repo (e.g. `git push -u origin $DEST_NAME` to open a PR) still works

**Database Handling**:
- The dump goes in `$DUMP_DIR`, made with `mktemp -d` in `${TMPDIR:-/tmp}`. Never put it inside a project: the docroot is often the project root, so it would be web-reachable, and `cp -a` would copy it into the clone
- Database export: `ddev export-db --file="$DUMP_PATH"`
- Database import: `ddev import-db --file="$DUMP_PATH"`
- `cleanup`, run by `trap ... EXIT`, removes `$DUMP_DIR` however the script ends. Don't use `$?` in it to detect failure: after Ctrl-C it is 0

**URL Replacement**:
- Searches and replaces both HTTPS and HTTP URLs
- URL pattern: `https://${PROJECT_NAME}.ddev.site` and `http://${PROJECT_NAME}.ddev.site`
- Uses WP-CLI flags: `--all-tables --precise --skip-columns=guid`
- GUID column is skipped (WordPress best practice)

**Advanced Features**:
- DDEV custom command metadata in header (Description, Usage, Example, CanRunGlobally)
- Interactive mode with user prompts for name and location
- Validation retry loop: if destination exists or name conflicts (in interactive/one-arg modes)
- Path resolution: distinguishes between names (no /) and paths (contains /)
- Tilde expansion for home directory paths
- Auto-start source project if not running using `ddev list` status check
- Validates WordPress project type from config.yaml
- Global DDEV project name validation to prevent conflicts
- Two-argument global mode ignores current working directory and fails fast on invalid inputs

## Testing

```bash
./tests/run.sh           # all tests, a few seconds
./tests/run.sh branch    # only tests whose name contains "branch"
./tests/lint.sh          # shellcheck (needs uvx)
```

Run both before committing a change to `wp-clone`. `~/.ddev/commands/host/wp-clone` is a symlink to this repo, so an edit is live as soon as it's saved. To try a risky edit first, test a copy: `WP_CLONE=/path/to/copy ./tests/run.sh`.

- The tests use a fake `ddev` (`tests/stub/ddev`) and real git repos in a temp folder. They never touch real DDEV projects or Docker, and refuse to run if `ddev` isn't the fake one.
- If `wp-clone` starts using another `ddev` command, add it to the fake one. Unknown commands fail on purpose.
- The fake can't show how the real DDEV reacts. After changing the export, copy, start or import steps, also make one real clone.
- Every failure test also checks that no dump is left, the source is unchanged, and the right clean-up commands are printed.

## Error Handling

The script validates:
- In in-project modes: script is run from within a DDEV project (checks `$DDEV_PROJECT` and `$DDEV_APPROOT`)
- `ddev` command is available in PATH and `jq` is available on host
- Source project exists (via `ddev list --json-output`) and is WordPress (checks `type:` in `.ddev/config.yaml`)
- Source git working tree is clean (if it's a git repo)
- With `--branch`: source has a `.git` directory and an `origin` remote, and the branch exists on `origin`
- Destination path does not exist
- New project name differs from source project name
- New project name is globally unique across all DDEV projects (via `ddev list`)
- Database dump was successfully created

If it fails or is interrupted after the destination folder is created, `cleanup` prints the commands that remove the unfinished clone. It doesn't delete the clone itself, since that can be a multi-GB copy worth inspecting. The printed `ddev delete` uses the project name on purpose: run from inside the clone, it would act on the *source* project if the copied config has a `name:` line.

The script uses `set -euo pipefail` for strict error handling.
