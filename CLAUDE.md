# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This repository contains a DDEV global custom command for cloning WordPress projects:

**`wp-clone`** - DDEV custom command that clones the current WordPress project (or a named source project) to a new location, including all files, database, and configuration with automatic URL search-replace.

## Core Functionality

The script performs these operations:
1. Validates source (current project) and destination
2. Exports database from current project to `ddev-temp/` directory
3. Copies all files (including `.ddev` config) to destination
4. Updates DDEV project name in destination's `config.yaml`
5. Starts the new DDEV project and imports the database
6. Runs `wp search-replace` to update URLs (both HTTP and HTTPS)
7. Cleans up temporary database dumps in both source and destination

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
- Updates destination config using `sed -i.bak "s/^name: .*/name: $NEW_NAME/"`
- Removes `.ddev/.imported-database` marker to allow fresh import

**Database Handling**:
- Uses `ddev-temp/` directory for database dumps (auto-imported by DDEV on `ddev start`)
- Dump filename format: `${NEW_NAME}_clone_db.sql.gz`
- Database export: `ddev export-db --file="ddev-temp/$DUMP_FILENAME"`
- Database import: `ddev import-db --file="ddev-temp/$DUMP_FILENAME"`

**URL Replacement**:
- Searches and replaces both HTTPS and HTTP URLs
- URL pattern: `https://${PROJECT_NAME}.ddev.site` and `http://${PROJECT_NAME}.ddev.site`
- Uses WP-CLI flags: `--all-tables --precise --recurse-objects --skip-columns=guid`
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

## Error Handling

The script validates:
- In in-project modes: script is run from within a DDEV project (checks `$DDEV_PROJECT` and `$DDEV_APPROOT`)
- `ddev` command is available in PATH and `jq` is available on host
- Source project exists (via `ddev list --json-output`) and is WordPress (checks `type:` in `.ddev/config.yaml`)
- Destination path does not exist
- New project name differs from source project name
- New project name is globally unique across all DDEV projects (via `ddev list`)
- Database dump was successfully created

The script uses `set -euo pipefail` for strict error handling.
