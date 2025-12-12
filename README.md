# DDEV WordPress Clone Scripts

Two utilities for cloning DDEV WordPress projects with database and automatic URL replacement.

## Scripts

### 1. `clone-wp` - Standalone Script

A standalone bash script that clones from one DDEV project directory to another.

**Usage:**
```bash
./clone-wp <existing_project_dir> <new_project_dir>
```

**Example:**
```bash
./clone-wp ~/sites/project1 ~/sites/project2
```

### 2. `wp-clone` - DDEV Custom Command

A DDEV global host command that clones the current project.

**Installation:**
```bash
# Create the global commands directory if it doesn't exist
mkdir -p ~/.ddev/commands/host

# Symlink the script
ln -s /path/to/this/repo/wp-clone ~/.ddev/commands/host/wp-clone
```

**Usage:**

Three modes are available:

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

**Help:**
```bash
ddev wp-clone --help
```

## What Gets Cloned

Both scripts clone:
- ✅ All project files
- ✅ Database (via export/import)
- ✅ DDEV configuration
- ✅ WordPress uploads, themes, plugins

Both scripts also:
- ✅ Update DDEV project name
- ✅ Replace URLs (both HTTP and HTTPS)
- ✅ Clean up temporary files
- ✅ Leave source project unchanged

## Requirements

- [DDEV](https://ddev.readthedocs.io/) installed and available in PATH
- WordPress project with WP-CLI enabled (standard in DDEV WordPress projects)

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
- GUID columns are skipped during search-replace (WordPress best practice)
- Source project is automatically started if not running (wp-clone only)
- Confirmation prompt shown before cloning proceeds

## License

MIT
