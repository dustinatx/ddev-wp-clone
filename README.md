# DDEV WordPress Clone

A DDEV custom command for cloning WordPress projects with database and automatic URL replacement.

## wp-clone - DDEV Custom Command

A DDEV global host command that clones a WordPress project to a new location (either the current project or a named source project).

**Installation:**
```bash
# Create the global commands directory if it doesn't exist
mkdir -p ~/.ddev/commands/host

# Symlink the script
ln -s /path/to/this/repo/wp-clone ~/.ddev/commands/host/wp-clone
```

**Usage:**

Four modes are available:

1. **Interactive Mode** - Prompts for project name and location:
   ```bash
   ddev wp-clone
   ```

2. **Name Only** - Creates in same parent directory as current project:
   ```bash
   ddev wp-clone new-project
   ```

3. **Full Path** - Creates at specified location:
   ```bash
   ddev wp-clone ~/dev/sites/new-project
   ddev wp-clone ../sibling-project
   ```

4. **Two-Argument Mode (run from any directory)** - Provide source DDEV project name and destination:
   ```bash
   ddev wp-clone source-project new-project
   ddev wp-clone source-project ~/dev/sites/new-project
   ```
   - If the destination has no `/`, it is created as a sibling of the source project directory.

**Help:**
```bash
ddev wp-clone --help
```

## What Gets Cloned

The script clones:
- ✅ All project files
- ✅ Database (via export/import)
- ✅ DDEV configuration
- ✅ WordPress uploads, themes, plugins

The script also:
- ✅ Updates DDEV project name
- ✅ Replaces URLs (both HTTP and HTTPS)
- ✅ Cleans up temporary files
- ✅ Leaves source project unchanged

## Requirements

- [DDEV](https://ddev.readthedocs.io/) installed and available in PATH
- WordPress project with WP-CLI enabled (standard in DDEV WordPress projects)
- `python3` (preferred) or `jq` available for parsing `ddev list --json-output`

## How It Works

1. Exports database from source project to `ddev-temp/` directory
2. Copies all files to destination
3. Updates DDEV project name in destination's `.ddev/config.yaml`
4. Starts the new project and imports database
5. Runs `wp search-replace` to update URLs:
   - `https://old-project.ddev.site` → `https://new-project.ddev.site`
   - `http://old-project.ddev.site` → `http://new-project.ddev.site`
6. Cleans up temporary database dumps

## Notes

- Destination must not already exist (prevents accidental overwrites)
- New project name must differ from source (prevents DDEV conflicts)
- New project name must be globally unique across all DDEV projects
- GUID columns are skipped during search-replace (WordPress best practice)
- Source project is automatically started if not running
- Confirmation prompt shown before cloning proceeds
- Interactive retry loop if destination exists or name conflicts with existing projects
- Two-argument mode ignores the current working directory and fails fast on invalid source/destination

## License

MIT
