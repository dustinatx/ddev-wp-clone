# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This repository contains two Bash scripts for cloning DDEV WordPress projects:

1. **`clone-wp`** - Standalone script that clones from one directory to another
2. **`wp-clone`** - DDEV global custom command that clones the current project

Both scripts clone WordPress projects including files and database, with automatic URL search-replace.

## Core Functionality (Both Scripts)

Both scripts perform these operations:
1. Validates source and destination
2. Exports database from source project to `ddev-temp/` directory
3. Copies all files (including `.ddev` config) to destination
4. Updates DDEV project name in destination's `config.yaml`
5. Starts the new DDEV project and imports the database
6. Runs `wp search-replace` to update URLs (both HTTP and HTTPS)
7. Cleans up temporary database dumps in both source and destination

## Usage

### clone-wp (Standalone Script)

```bash
./clone-wp <existing_project_dir> <new_project_dir>
```

Example:
```bash
./clone-wp project1 project2
```

### wp-clone (DDEV Custom Command)

The `wp-clone` script is designed as a DDEV global host command. To install:

```bash
ln -s /path/to/this/repo/wp-clone ~/.ddev/commands/host/wp-clone
```

**Three usage modes:**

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

**Behavior:**
- Must be run from within a DDEV WordPress project
- Uses current project as source (via `$DDEV_PROJECT` and `$DDEV_APPROOT`)
- Automatically starts source project if not running
- Shows confirmation summary before proceeding
- DDEV project name is derived from destination path basename
- Validates WordPress installation (requires wp-cli)

## Key Technical Details

**DDEV Configuration**:
- Reads project name from `.ddev/config.yaml` using `awk '/^name:/{print $2; exit}'` (clone-wp only)
- For wp-clone, uses `$DDEV_PROJECT` environment variable for source name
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

**wp-clone Specific Features**:
- DDEV custom command metadata in header (Description, Usage, Example, Flags)
- Interactive mode with user prompts for name and location
- Path resolution: distinguishes between names (no /) and paths (contains /)
- Tilde expansion for home directory paths
- Auto-start source project if not running using `ddev status` check
- Validates WordPress via `ddev wp --info`

## Error Handling

**clone-wp validates:**
- Both arguments are provided
- `ddev` command is available in PATH
- Source directory exists and contains `.ddev/` directory
- Destination directory does not exist
- `.ddev/config.yaml` exists and contains a `name:` field
- New project name differs from old project name (prevents DDEV conflicts)
- Database dump was successfully created

**wp-clone validates:**
- Script is run from within a DDEV project (checks `$DDEV_PROJECT` and `$DDEV_APPROOT`)
- `ddev` command is available in PATH
- Current project is WordPress (via `ddev wp --info`)
- Destination path does not exist
- New project name differs from source project name
- Database dump was successfully created

Both scripts use `set -euo pipefail` for strict error handling.
