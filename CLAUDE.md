# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Overview

This repository contains a single Bash script (`clone-wp`) that clones DDEV WordPress projects, including both files and database, with automatic URL search-replace.

## Core Functionality

The `clone-wp` script performs these operations:
1. Validates source and destination directories
2. Exports database from source project to `ddev-temp/` directory
3. Copies all files (including `.ddev` config) to destination
4. Updates DDEV project name in destination's `config.yaml`
5. Starts the new DDEV project and imports the database
6. Runs `wp search-replace` to update URLs (both HTTP and HTTPS)
7. Cleans up temporary database dumps

## Usage

```bash
./clone-wp <existing_project_dir> <new_project_dir>
```

Example:
```bash
./clone-wp project1 project2
```

## Key Technical Details

**DDEV Configuration**:
- Reads project name from `.ddev/config.yaml` using `awk '/^name:/{print $2; exit}'`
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

## Error Handling

The script validates:
- Both arguments are provided
- `ddev` command is available in PATH
- Source directory exists and contains `.ddev/` directory
- Destination directory does not exist
- `.ddev/config.yaml` exists and contains a `name:` field
- New project name differs from old project name (prevents DDEV conflicts)
- Database dump was successfully created

Uses `set -euo pipefail` for strict error handling.
