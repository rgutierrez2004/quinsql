# QuinSQL — TUI / Interactive Mode

[← Back to User Guide](USERGUIDE.md)

---

## Table of Contents

- [Overview](#overview)
- [Launching the TUI](#launching-the-tui)
- [Screen Layout](#screen-layout)
- [Profile Picker](#profile-picker)
- [The REPL Prompt](#the-repl-prompt)
  - [Entering SQL](#entering-sql)
  - [Submitting a statement](#submitting-a-statement)
  - [Editing shortcuts](#editing-shortcuts)
  - [History navigation](#history-navigation)
  - [Autocompletion](#autocompletion)
- [The Scrollback Area](#the-scrollback-area)
  - [Scroll mode](#scroll-mode)
- [Output Formats](#output-formats)
- [SQL\*Plus Commands in the TUI](#sqlplus-commands-in-the-tui)
  - [Substitution variables and prompts](#substitution-variables-and-prompts)
- [Slash Commands](#slash-commands)
  - [/connect](#connect)
  - [/profile](#profile)
  - [/format](#format)
  - [/clear](#clear)
  - [/history](#history)
  - [/edit](#edit)
  - [/catalog](#catalog)
  - [/graph](#graph)
  - [/audit](#audit)
  - [/deepsec](#deepsec)
  - [/ask](#ask)
  - [/skills](#skills)
  - [/schedule](#schedule)
  - [/quit](#quit)

---

## Overview

[^ top](#table-of-contents)

The TUI (Terminal User Interface) is the interactive mode of QuinSQL. It provides a full-screen
terminal experience with a multi-line SQL editor, live schema-aware completion, result display,
and a persistent scrollback area that keeps the full session history visible.

---

## Launching the TUI

[^ top](#table-of-contents)

```bash
# Pick a profile interactively
quinsql

# Connect directly to a saved profile
quinsql connect dev-hr
```

---

## Screen Layout

[^ top](#table-of-contents)

```
┌──────────────────────────────────────────────────────────────────────┐
│  Status bar — profile, connection state, catalog / model chips,      │
│               blast-radius indicator                                  │
├──────────────────────────────────────────────────────────────────────┤
│                                                                      │
│  Scrollback area — all previous output for this session              │
│  (query results, messages, errors, SQL*Plus output)                  │
│                                                                      │
├──────────────────────────────────────────────────────────────────────┤
│  Hint / key-binding bar                                              │
├──────────────────────────────────────────────────────────────────────┤
│  HR@dev-hr ▸ _   (REPL prompt + input area)                          │
└──────────────────────────────────────────────────────────────────────┘
```

**Status bar** — shows the current user, profile name, connection string, a
`model <name>` chip (the configured LLM, or `model none` when AI is not set up),
and a color-coded blast-radius indicator for the last classified statement:

| Color | Classification |
|---|---|
| Green | READ (SELECT) |
| Yellow | WRITE (INSERT / UPDATE / DELETE / MERGE) |
| Blue | DDL (CREATE / ALTER / DROP / ...) |
| Red | DESTRUCTIVE or UNKNOWN |

**Scrollback area** — all output since connecting accumulates here. Scroll up to review earlier
results without losing your current input.

**Input area** — the REPL prompt at the bottom where you type SQL and slash-commands.

---

## Profile Picker

[^ top](#table-of-contents)

When QuinSQL starts without a profile argument, it shows the interactive profile picker:

```
┌─ Select a profile ─────────────────────────────────────────┐
│                                                            │
│   ▶  dev-hr         HR@localhost:1521/XEPDB1               │
│      prod-hr        HR@db.prod.example.com:1521/HRPDB      │
│      sys-dba        SYS@db.example.com:1521/CDB1 [SYSDBA]  │
│                                                            │
└────────────────────────────────────────────────────────────┘
```

| Key | Action |
|---|---|
| `↑` / `↓` | Move selection |
| `Enter` | Connect to selected profile |
| `Esc` | Exit |

---

## The REPL Prompt

[^ top](#table-of-contents)

### Entering SQL

[^ top](#table-of-contents)

Type SQL directly at the prompt. Multi-line SQL is supported: press `Enter` to continue on
the next line without submitting.

```sql
HR@dev-hr ▸ SELECT employee_id,
              last_name,
              salary
            FROM employees
            WHERE department_id = 90;
```

### Submitting a statement

[^ top](#table-of-contents)

| Method | Use case |
|---|---|
| `;` at the end of the last line + `Enter` | SQL statements |
| `/` on its own line + `Enter` | SQL statements or PL/SQL blocks |
| `Enter` on a completed PL/SQL block ending with `/` | PL/SQL procedures, functions, packages |

PL/SQL blocks (`DECLARE`, `BEGIN`, `CREATE PROCEDURE…`) run when you enter `/` on its own line — `;` alone does not submit them.

**Examples:**

```sql
-- Submit with semicolon
SELECT SYSDATE FROM dual;

-- Submit PL/SQL block with slash terminator
BEGIN
  DBMS_OUTPUT.PUT_LINE('Hello, QuinSQL');
END;
/
```

### Editing shortcuts

[^ top](#table-of-contents)

| Key | Action |
|---|---|
| `Ctrl+C` | Clear the current input buffer |
| `Ctrl+D` | Exit QuinSQL |
| `Ctrl+U` | Delete from cursor to start of line |
| `Ctrl+K` | Delete from cursor to end of line |
| `Ctrl+L` | Clear the scrollback area |
| `Home` | Move cursor to start of current line |
| `End` | Move cursor to end of current line |
| `Ctrl+H` | Move cursor to start of current line |
| `Ctrl+E` | Move cursor to end of current line |
| `Left` / `Right` | Move cursor one character |
| `Backspace` / `Delete` | Delete character |
| `Shift+Tab` | Enter scroll mode (see below) |

### History navigation

[^ top](#table-of-contents)

Press `↑` or `↓` when the cursor is at position 0 (start of the input area) to cycle through
previously executed statements. Moving the cursor right even one character puts you in edit mode,
where `↑` / `↓` instead move within the current multi-line statement.

Use `/history` for full search and management of the history — see [/history](#history).

### Autocompletion

[^ top](#table-of-contents)

Autocompletion is **type-sensitive** — the popup opens automatically as you type and narrows
in real time to match what you have entered so far. You do not need to press `Tab` to open it.

**How it works:**

1. Start typing at the prompt. As soon as QuinSQL recognises a prefix that could match a schema,
   table, column, keyword, or command, a popup appears above the input line listing all candidates
   that start with the characters you have typed.

   ```
   HR@dev-hr ▸ SELECT * FROM HE
                              ┌─────────────────────────┐
                              │ HEALTH                  │
                              │ HEALTH_ARCHIVE          │
                              │ HELPDESK                │
                              └─────────────────────────┘
   ```

2. Use `↑` / `↓` to move through the popup, then press `Tab` to accept the highlighted
   candidate. The text is inserted at the cursor.

3. After completing a **schema name**, QuinSQL automatically appends a `.` separator and the
   popup refreshes to show the objects available inside that schema:

   ```
   HR@dev-hr ▸ SELECT * FROM HEALTH.
                                     ┌──────────────────────────┐
                                     │ APPOINTMENTS             │
                                     │ DOCTORS                  │
                                     │ PATIENTS                 │
                                     │ PROCEDURES               │
                                     └──────────────────────────┘
   ```

4. Select a table and press `Tab` again. The full `SCHEMA.TABLE` name is inserted at the prompt
   and the popup closes.

The same drill-down behaviour applies anywhere object names are expected — `FROM`, `JOIN`,
`INSERT INTO`, `UPDATE`, `DESCRIBE`, and so on.

**What is completed:**

| Context | Candidates shown |
|---|---|
| After `FROM`, `JOIN`, `UPDATE`, etc. | Schemas, then tables/views/synonyms within a schema |
| After `SELECT`, `WHERE`, `ORDER BY` | Column names scoped to tables already in the query |
| Table alias prefix (`a.`) | Columns of the aliased table — e.g. `FROM hr.employees a` then `a.` shows `EMPLOYEE_ID`, `LAST_NAME`, … |
| Package calls | Package names, then procedures/functions within a package |
| SQL keywords | Oracle SQL reserved words and functions (`SELECT`, `FROM`, `WHERE`, `SET`, `CREATE`, `INSERT`, `UPDATE`, `DELETE`, …) |
| `/` at prompt start | QuinSQL slash-commands |
| `SET <option>` values | `ON` / `OFF` for `SERVEROUTPUT`, `FEEDBACK`, `HEADING`, `ECHO`, `TIMING`, `VERIFY`, etc. |
| SQL\*Plus commands | `DESCRIBE`, `SPOOL`, `DEFINE`, `UNDEFINE`, `PROMPT`, `PAUSE`, `ACCEPT`, `VARIABLE`, `PRINT`, `EXECUTE`, `WHENEVER`, `COLUMN`, `LOAD`, `UNLOAD` |

**Popup controls:**

| Key | Action |
|---|---|
| _(type characters)_ | Open / narrow the popup automatically |
| `↑` / `↓` | Move selection up / down |
| `Tab` | Accept selected candidate and insert at cursor |
| `Esc` | Dismiss the popup without inserting |

Autocompletion works from the local schema catalog. If the catalog has not been loaded yet,
run `/catalog load` first (see [/catalog](#catalog)).

SQL\*Plus commands are offered at the start of a line too — `HO`+`Tab` completes
to `HOST`, `CL` to `CLEAR`, and so on for every implemented command. `SET`,
`SHOW`, `WHENEVER`, `CLEAR` and `TIMING` complete their own option and value
lists (`SET FE` → `FEEDBACK`, `SET FEEDBACK O` → `ON`/`OFF`,
`WHENEVER SQLERROR EX` → `EXIT`) — while typing those arguments, object and
keyword completion is suppressed so the popup shows only valid choices.

---

## The Scrollback Area

[^ top](#table-of-contents)

Every query result, message, and error produced during the session is appended to the
scrollback area. The scrollback is preserved for the duration of the session, up to a
configurable cap — the oldest lines are dropped past the limit:

| `config.toml` key (`[ui]` section) | Default | Effect |
|---|---|---|
| `scrollback_lines` | `100000` | Maximum scrollback lines kept (`0` = unlimited) |
| `frame_interval_ms` | `16` | Minimum ms between screen redraws while a script or pasted batch is running (interactive input always redraws immediately) |
| `clipboard` | `"auto"` | Clipboard transport for `/copy` / `Ctrl+Y`: `auto` (OS clipboard, falling back to the terminal OSC 52 escape), `osc52`, or `system` |
| `clipboard_max_bytes` | `1000000` | Upper bound (bytes) for a single `/copy` — terminals cap OSC 52 payloads |

### Scroll mode

[^ top](#table-of-contents)

When a query returns many rows, the result is displayed in the scrollback area and the prompt
returns immediately. To scroll up and review earlier output:

Press `Shift+Tab` to enter **scroll mode**. The hint bar changes to show the available keys:

```
scroll mode  ↑↓ scroll · PgUp/PgDn page · Home/^H top · End/^E bottom · ←→ pan · ^Y copy · ^C/Esc exit
```

| Key | Action |
|---|---|
| `↑` / `↓` | Scroll 3 lines up / down |
| `PageUp` / `PageDown` | Scroll 10 lines up / down |
| `Home` or `Ctrl+H` | Jump to the oldest output (top of scrollback) |
| `End` or `Ctrl+E` | Jump to the newest output (bottom / current prompt) |
| `←` / `→` | Pan horizontally (wide output) |
| `Ctrl+C` or `Esc` | Exit scroll mode and return to the prompt |

> **Tip:** Holding `↑` fills the key buffer with repeated scroll events. Press `Ctrl+C` to
> interrupt immediately — QuinSQL clears the buffer and exits scroll mode at once.

Press `Shift+Tab` again or `Ctrl+C` / `Esc` to return to the input prompt.

### Copying results

[^ top](#table-of-contents)

Terminal mouse selection only captures the cells currently on screen. `/copy` puts
the **full** result — all rows and columns, at full width — on the clipboard:

| Command | Clipboard content |
|---|---|
| `/copy` | Last result grid as rendered plain text, full width |
| `/copy csv` / `/copy json` / `/copy md` | Last result exported as CSV / JSON / Markdown |
| `/copy sql` | The last executed statement |
| `/copy all` | The entire scrollback as plain text |

In scroll mode, `Ctrl+Y` is the same as `/copy` (and stays in scroll mode).

When the OS clipboard is unavailable (SSH, headless), `auto` mode falls back to the
terminal's OSC 52 escape — supported by Windows Terminal, iTerm2, kitty, WezTerm,
Alacritty, foot, GNOME Terminal ≥ 3.52, and tmux with `set-clipboard on`. Set
`[ui] clipboard = "osc52"` to force the escape, or `"system"` for OS-clipboard only.

---

## Output Formats

[^ top](#table-of-contents)

Change the display format for `SELECT` results at any time using `/format`:

| Format | Command | Description |
|---|---|---|
| Table | `/format table` | Aligned, box-drawn grid (default) |
| CSV | `/format csv` | Comma-separated values |
| JSON | `/format json` | JSON array of objects |
| Markdown | `/format md` | Markdown table |

The format persists for the current session. Reset with `/format table`.

---

## SQL\*Plus Commands in the TUI

[^ top](#table-of-contents)

All SQL\*Plus-compatible commands work in the TUI the same way as in CLI script mode.
Type them at the prompt and press Enter:

```sql
SET FEEDBACK OFF
SET LINESIZE 200
SET PAGESIZE 50
SET SERVEROUTPUT ON

DESCRIBE employees

SPOOL /tmp/output.log
SELECT * FROM employees WHERE rownum <= 10;
SPOOL OFF
```

`SPOOL <file>` accepts an optional `CREATE` / `REPLACE` (default) / `APPEND`
mode and quoted paths (`SPOOL "C:\temp\my file.out" REPLACE`); `.lst` is
appended when the file name has no extension.  In scripts (`@file`,
`quinsql file`, scheduled jobs) `SET TERMOUT OFF` suppresses screen output
while the spool file still receives everything.

Several `SET` options may share one line, as in SQL\*Plus
(`SET FEEDBACK OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED`).

`@script [args]` / `START script [args]` run a script with `args` bound to
`&1..&n`; the file is searched in the working directory, the calling
script's directory, then each `SQLPATH` (or `ORACLE_PATH`) directory, with
`.sql` assumed when the name has no extension. `@@script` is always relative
to the calling script.

**Login scripts.** When the TUI starts, and again after every `/connect` or
`CONNECT`, QuinSQL runs the site profile (`[compat] site_profile` in
`config.toml`, or `$ORACLE_HOME/sqlplus/admin/glogin.sql` when present) and
then `login.sql` (working directory, else `SQLPATH`), exactly like SQL\*Plus
`glogin.sql`/`login.sql`. Their output appears in the scrollback right after
the connection banner. Put your usual `SET LINESIZE …`, `SET SERVEROUTPUT ON`,
`COLUMN … FORMAT …` there once instead of retyping them. Disable with
`[compat] login_script = false`.

`SHOW` topics are supported too:

```sql
SHOW USER            -- connected user (from the live session)
SHOW RELEASE         -- database release number
SHOW PARAMETER ldap  -- V$PARAMETER entries matching a filter
SHOW SPPARAMETER     -- V$SPPARAMETER entries
SHOW CON_NAME        -- current container (also CON_ID, PDBS, SGA, EDITION)
SHOW ERRORS          -- compilation errors
SHOW LINESIZE        -- any session setting (DEFINE, VERIFY, FEEDBACK, …)
```

Display settings (`PAGESIZE`, `LINESIZE`, `WRAP`, `NEWPAGE`) apply to script
and SPOOL output.  The interactive grid keeps a single heading and sizes
columns to the terminal rather than paginating or splitting into column
bands; `NULL`, `COLSEP`, `FEEDBACK`, `ECHO` and `TIMING` apply everywhere.

Reports (`COLUMN` formats, `BREAK`/`COMPUTE`, `TTITLE`/`BTITLE`/`REPHEADER`/
`REPFOOTER`) work on the console too: masks, multi-line headings, `JUSTIFY`,
per-column `NULL`, break and compute rows all render in the scrollback, and
titles print once above/below the grid — there is no paging, no repeated
headings, and `SKIP PAGE` degrades to one blank line.  Paging, per-column
overflow (`WRAPPED`/`TRUNCATED`), folds, `SET UNDERLINE`, `SET RECSEP` and
`SET NUMWIDTH` remain script/SPOOL-only — see
[Reports](USERGUIDE-CLI.md#sqlplus-script-compatibility) in the CLI guide.

`SET SQLFORMAT` / `SET MARKUP CSV` change the console output format too
(CSV/JSON/Markdown render in the scrollback instead of the grid) and drive
SPOOL output as well — `/format` only affects the interactive console. `SET
LONG` caps LOB display length and `TIMING START/SHOW/STOP` works from the
prompt; details in the CLI guide's compatibility section.

`HOST <cmd>` / `! cmd` / `$ cmd` run an OS command and show its captured
stdout/stderr in the scrollback (also written to the SPOOL file).  The exit
status is recorded for `WHENEVER OSERROR`.  Interactive host programs
(`vi`, `top`, `less`, …) are **not** supported inside the TUI — the session
owns the terminal in raw mode.  Use [`/edit`](#edit) to open `$EDITOR`
instead.  Bare `HOST` prints SP2-0734 — an interactive shell is not supported.
On Windows the console output code page is set to UTF-8 for the session so
accented characters in tool output (e.g. `HOST dir` on `café.txt`) display
correctly.  `tree` is a known exception: when piped it converts its
box-drawing characters to `+---`/`¦` itself, so use `HOST tree /A` for
clean ASCII output.

`CLEAR SCREEN` (or `CLEAR SCR`) empties the scrollback and re-adds the
session banner — the same as `/clear`.

### Substitution variables and prompts

`&var` / `&&var` references are expanded on every line before it runs — in SQL, in
`SPOOL`/`@`/`SET`/`COLUMN` arguments, in typed statements and in scripts alike. Script
arguments arrive as `&1 … &n` (`@report.sql 2026 09`), and a single dot ends a variable
name (`&ts..out` → `20260922_151644.out`).

When a statement references a variable that is not defined, the TUI pauses and asks for it
in the scrollback; the next Enter is the answer, not a new statement:

```
system@prod ▸ SELECT * FROM emp WHERE deptno = &dept;
  Enter value for dept:
  10
old   1: SELECT * FROM emp WHERE deptno = &dept
new   1: SELECT * FROM emp WHERE deptno = 10
  …result grid…
```

- `&var` — the value is used for this statement only; the next statement asks again.
- `&&var` — asked once, then kept for the session like `DEFINE`.
- `ACCEPT`, `PAUSE` and `CONNECT user` typed at the prompt pause the same way.
- `PASSW[ORD] [user]` prompts `Old password:` / `New password:` /
  `Retype new password:` with hidden input (the old-password prompt is skipped
  when a privileged session names another user). Passwords are never echoed,
  logged, audited, or written to history.
- Inside an `@script` the script resumes at the same statement once you answer.
- `SET VERIFY OFF` hides the `old`/`new` lines; `SET DEFINE OFF` disables expansion
  entirely (for data containing `&`); `SET DEFINE ~` switches the character.

See [SQL\*Plus Script Compatibility](USERGUIDE-CLI.md#sqlplus-script-compatibility) in the
CLI guide for the full list of supported commands.

---

## Slash Commands

[^ top](#table-of-contents)

Slash commands start with `/` and are specific to QuinSQL. They do not go through the Oracle
database — they control the QuinSQL session, catalog, audit, and display.

Type `/` at any time to see the available commands.

---

### /connect

[^ top](#table-of-contents)

Switches to a different connection profile without restarting QuinSQL.

```
/connect <profile-name>
/conn <profile-name>
/connect              (shows the profile picker)
```

**Examples:**

```
/connect prod-hr
/conn dev-hr
/connect              -- opens interactive profile picker
```

For external identity profiles (`oci`/`entra` — see
[USERGUIDE-DDS.md](USERGUIDE-DDS.md)) three login flags are accepted:

| Flag | Effect |
|---|---|
| `--fresh` | Ignore the token cache and the refresh token: new sign-in + new app token |
| `--login` | `--fresh` plus `prompt=login`: the IdP asks for credentials even with SSO alive |
| `--no-browser` | Do not open a browser; print the URL / device code only |

They are not valid for `ldap`/`ad` profiles — a directory login rebinds on
every connect anyway (`--login are only valid for oci/entra profiles …`).

**Same-profile carry-over:** `/connect <same external profile>`
re-authenticates *and* keeps the current `/deepsec` edits — the edited
end-user context is re-pushed onto the new session, so this is also how new
group membership reaches the session. Switching to a *different* profile
always starts with a clean login-baseline context.

**Disconnected state:** a failed `CONNECT` (typed or inside a `@` script)
leaves the session disconnected — SQL\*Plus semantics. The prompt then reads
`(not connected) ▸` and every statement reports `SP2-0640: Not connected`
until a `CONNECT user/password[@dsn]` succeeds or `/connect <profile>`
switches profiles. Quitting is unaffected — there is no open transaction
while disconnected, so `/quit` exits immediately.

---

### /profile

[^ top](#table-of-contents)

Lists saved profiles or views and changes the safety policy for a specific profile.

```
/profile list
/profile policy <name>
/profile policy <name> <preset>
/profile policy <name> <field>=<value>
```

**Policy presets:**

| Preset | Description |
|---|---|
| `global` | Use the application-wide default policy |
| `open` | Allow all statements without confirmation |
| `confirm-writes` | Confirm DML/DDL; approve destructive |
| `plan-approval` | Require approval for everything above READ |

**Individual policy fields** (`<field>=<value>`):

| Field | Controls |
|---|---|
| `read` | SELECT statements |
| `write` | INSERT / UPDATE / DELETE / MERGE |
| `ddl` | CREATE / ALTER / DROP / TRUNCATE |
| `destructive` | DROP TABLE, TRUNCATE with data loss risk |
| `session` | ALTER SESSION, SET ROLE |
| `unknown` | Unclassified statements (defaults to most restrictive) |

**Values for each field:** `allow` · `confirm` · `plan` · `deny`

**Examples:**

```
/profile list
/profile policy dev-hr
/profile policy dev-hr open
/profile policy prod-hr confirm-writes
/profile policy prod-hr destructive=plan
/profile policy dev-hr write=allow ddl=confirm
```

---

### /format

[^ top](#table-of-contents)

Changes the output format for `SELECT` results in the current session.

```
/format <fmt>
/f <fmt>
```

| Value | Description |
|---|---|
| `table` | Aligned grid (default) |
| `csv` | Comma-separated values |
| `json` | JSON array of objects |
| `md` | Markdown table |

**Examples:**

```
/format json
/f csv
/format table
```

---

### /clear

[^ top](#table-of-contents)

Clears the scrollback area and redraws the QuinSQL banner.

```
/clear
```

---

### /history

[^ top](#table-of-contents)

Shows, searches, and manages the command history for the current profile.

```
/history
/history <search-term>
/history filter <search-term>
/history delete <id>
/history delete <range>
/history delete <list>
/history clear
```

| Subcommand | Description |
|---|---|
| _(none)_ | Show all history entries with IDs |
| `<text>` | Show entries matching `<text>` |
| `filter <text>` | Same as above |
| `delete <id>` | Remove a single entry by ID |
| `delete <range>` | Remove a range of entries, e.g. `44-48` |
| `delete <list>` | Remove specific entries, e.g. `30,41,48` or `1-3,10,20-22` |
| `clear` | Remove all history for this profile |

**Examples:**

```
/history
/history employees
/history filter CREATE TABLE
/history delete 42
/history delete 44-48
/history delete 30,41,48
/history delete 1-3,10,20-22
/history clear
```

---

### /edit

[^ top](#table-of-contents)

Opens a file in the built-in SQL editor or an external editor.

```
/edit <file>
```

The built-in editor (when `editor = "builtin"` in configuration) opens a Vi-style editor
inside the QuinSQL terminal:

| Key | Action |
|---|---|
| `i` / `a` | Enter insert mode |
| `Esc` | Return to normal mode |
| `hjkl` | Move cursor (normal mode) |
| `w` / `b` | Word forward / backward |
| `gg` / `G` | Jump to top / bottom |
| `dd` | Delete line |
| `u` / `Ctrl+R` | Undo / redo |
| `v` | Visual select |
| `/` | Search forward; `n` / `N` next / previous |
| `Ctrl+S` | Save |
| `Ctrl+Q` | Quit (prompts if unsaved changes) |
| `Ctrl+E` | Open in system `$EDITOR` |

If `editor` is set to an external editor (`vim`, `nano`, `code`, etc.), that editor is launched
in the terminal and control returns to QuinSQL when the editor exits.

**Examples:**

```
/edit /tmp/report.sql
/edit ~/scripts/cleanup.sql
```

---

### /catalog

[^ top](#table-of-contents)

Manages the local schema catalog — a snapshot of the database's objects and privilege graph
stored locally for fast autocompletion, graph analysis, and browsing without round-trips.

```
/catalog status
/catalog load [--schema <schema>]
/catalog load security
/catalog schemas
/catalog tables [--schema <schema>]
/catalog users [--with-access-to <schema>] [--open] [--expired] [--locked]
/catalog roles
/catalog privileges --user <user> [--effective]
/catalog privileges --role <role>
/catalog delete
```

| Subcommand | Description |
|---|---|
| `status` | Show catalog freshness, loaded schemas, last refresh time |
| `load` | Load / refresh all objects for all schemas — also refreshes column type spellings (e.g. `VARCHAR2(10 CHAR)`); snapshots loaded before type-length support show bare type names until refreshed |
| `load --schema S` | Load / refresh a specific schema |
| `load security` | Load the privilege and role graph |
| `schemas` | List all known schemas |
| `tables` | List tables for all or a specific schema |
| `users` | List database users with optional filters |
| `roles` | List all roles |
| `privileges --user U` | Show privileges granted to a user |
| `privileges --user U --effective` | Show the full privilege set after role expansion |
| `privileges --role R` | Show privileges granted to a role |
| `delete` | Remove the local catalog snapshot |

**Examples:**

```
/catalog status
/catalog load
/catalog load --schema HR
/catalog load security
/catalog schemas
/catalog tables --schema SH
/catalog users --locked
/catalog users --with-access-to HR
/catalog privileges --user SCOTT
/catalog privileges --user SCOTT --effective
/catalog privileges --role DBA
```

---

### /graph

[^ top](#table-of-contents)

Analyzes and visualizes the schema dependency graph and security privilege graph.
The catalog must be loaded before most graph commands work.

```
/graph deps <object> [--depth <n>] [--direction up|down|both]
/graph impact <object> [--depth <n>]
/graph path <from> <to>
/graph metrics [--schema <schema>] [--top <n>] [--orphans]
/graph cycles [--schema <schema>]
/graph coupling [--top <n>]
/graph show [--schema <schema>] [--layout hier|fd]
/graph show security
/graph export [--dot | --json] [--output <file>]
/graph refresh [--scope <schema1,schema2>]
```

| Subcommand | Description |
|---|---|
| `deps <obj>` | Show objects that depend on `<obj>` (default `--direction up`; use `down` for what `<obj>` references) |
| `impact <obj>` | Show objects that depend on `<obj>` (what breaks if it changes) |
| `path <from> <to>` | Find the dependency path between two objects |
| `metrics` | Object centrality, fan-in/fan-out, complexity metrics |
| `cycles` | Detect circular dependencies |
| `coupling` | Most-coupled object pairs |
| `show` | Render an interactive dependency graph in the terminal |
| `show security` | Render the privilege and role graph |
| `export` | Export the graph to DOT or JSON format |
| `refresh` | Reload graph data from the database |

**Direction options for `deps`:**

| Value | Meaning |
|---|---|
| `down` | Objects that `<obj>` references (dependencies) |
| `up` | Objects that reference `<obj>` (dependents) |
| `both` | Both directions |

**Examples:**

```
/graph deps HR.EMPLOYEES
/graph deps HR.EMPLOYEES --depth 3 --direction both
/graph impact HR.DEPARTMENTS
/graph path HR.EMPLOYEES HR.LOCATIONS
/graph cycles --schema SH
/graph metrics --top 10
/graph show --schema HR
/graph show security
/graph export --dot --output /tmp/schema.dot
/graph export --json --output /tmp/schema.json
/graph refresh --scope HR,SH
```

---

### /audit

[^ top](#table-of-contents)

Queries the QuinSQL audit journal — a local log of every statement executed in this session
and previous sessions for the current profile.

By default `/audit` shows the **50 most recent** entries.

```
/audit
/audit --last <n>
/audit --actor <source>
/audit --radius <read|write|ddl|destructive>
/audit --since <timestamp>
/audit --search <text>
/audit --export <file>
```

| Option | Description |
|---|---|
| _(none)_ | Show the 50 most recent entries (default) |
| `--last <n>` | Show the last `n` entries |
| `--actor <source>` | Filter by initiator type (see SOURCE column below) |
| `--radius <level>` | Filter by blast-radius classification |
| `--since <timestamp>` | Show entries after a specific time (ISO 8601) |
| `--search <text>` | Full-text search in the SQL text |
| `--export <file>` | Export the full journal to a JSONL file |

**Output columns:**

| Column | Description |
|---|---|
| `#` | Row number within the current result set |
| `DATE/TIME` | Date and time the statement was executed (`YYYY-MM-DD HH:MM:SS`) |
| `SOURCE` | Who initiated the statement — see values below |
| `RADIUS` | Blast-radius classification: `read`, `write`, `ddl`, `destructive` |
| `STATEMENT` | First 52 characters of the SQL text |
| `OUTCOME` | `✔ success`, `✘ error`, or `⊘ cancelled/denied` |

**SOURCE values:**

| Value | Meaning |
|---|---|
| `user` | Typed interactively at the REPL prompt |
| `ai-ask` | Generated by `/ask` (AI natural language query) |
| `agent` | Generated by `/agent` (AI plan/approve workflow) |
| `script:name` | Executed from a SQL script file |
| `mcp:tool` | Called via an MCP tool |

AI-generated rows carry gate labels such as `AiConfirmed`, `AiProposal`,
`AiAnswer`, `SkillScript`, `AiAbandoned` — see
[AI Guide → Audit trail](USERGUIDE-AI.md#audit-trail).

> The Oracle database username is not stored in the SOURCE column — it is determined by the
> connection profile used for the session.

**Examples:**

```
/audit
/audit --last 20
/audit --radius destructive
/audit --actor user
/audit --actor script:sh_install.sql
/audit --since 2025-01-01
/audit --search "DROP TABLE"
/audit --export /tmp/audit-export.jsonl
/audit --last 100 --search "DELETE"
```

---

### /deepsec

[^ top](#table-of-contents)

Deep Data Security: inspect and mutate the end-user security context of an
external profile (`oci`/`entra`/`ldap`/`ad`) and evaluate the access it really
produces. `/deepsec` on a local profile prints
`profile '<name>' is a local profile — no end-user context`. Full background,
every flag and the lab it all comes from:
[USERGUIDE-DDS.md](USERGUIDE-DDS.md).

| Subcommand | What it does |
|---|---|
| `/deepsec euc [--raw] [--token access\|id\|app]` | The end-user context + status as two JSON documents; `--raw` the application document as sent; `--token` one raw token on demand |
| `/deepsec set <path>=<value>` | `attributes.<SCHEMA>.<CTX>.<name>`, `data_roles+=<ROLE>`, `identity.key`/`identity.name` (ldap/ad) |
| `/deepsec unset <path>` | `attributes.<SCHEMA>.<CTX>.<name>` (restores the schema default), `data_roles-=<ROLE>` |
| `/deepsec reset` | Drop edits back to the login baseline + `--dds`, re-push |
| `/deepsec clear` | Detach the context — the session continues as the application/pool account |
| `/deepsec eval [--verbose] [--contexts] [--explain]` | Effective access: active roles with origins, per-object grants, predicate attributes resolved |

`/deepsec euc` output (trimmed):

```
▸ end-user context
{ "profile":  { "name": "ENTRA-obo", "type": "entra", "access": "on-behalf-of" },
  "identity": { "kind": "token", "subject": "alice@<my_company>.onmicrosoft.com", … },
  "data_roles": ["DDSLAB_SALESREP_ROLE"],
  "attributes": { "DDSLAB.LAB_CTX": { "network_zone": "CORP", "department": "" } } }
▸ status
{ "session": { "end_user": "alice@…", "account": "DDSLAB_APP", "attached": true },
  "pushed":  { "at": "…", "payload_bytes": 1842, "dirty": false },
  "token_lifetimes": { "user": "47m", "app": "58m", "user_renewable": true },
  "provenance": { "data_roles.DDSLAB_SALESREP_ROLE": "token", … } }
```

Every `set`/`unset`/`reset`/`clear` rebuilds and re-pushes the complete
document through the normal policy gate and audit (a `[Y/n]` prompt appears
under a `confirm` policy). Examples with their expected output:

```
alice@OCI-obo ▸ /deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
  attributes.DDSLAB.LAB_CTX.network_zone = "CORP"
  DDS context pushed (0 roles, 3 attributes incl. defaults, ≈106 bytes)

alice@OCI-obo ▸ /deepsec unset attributes.DDSLAB.LAB_CTX.network_zone
  unset attributes.DDSLAB.LAB_CTX.network_zone
  DDS context pushed (0 roles, 3 attributes incl. defaults, ≈99 bytes)

alice@OCI-obo ▸ /deepsec set data_roles+=DDSLAB_CATALOG_ROLE
  data_roles = ["DDSLAB_CATALOG_ROLE"]
  DDS context pushed (1 roles, 3 attributes incl. defaults, ≈128 bytes)

alice@OCI-obo ▸ /deepsec clear
  alice end-user security context is no longer attached; session continues as application identity DDSLAB_APP (/deepsec reset re-attaches)
  server-side attributes reset to defaults

DDSLAB_APP@OCI-obo ▸ /deepsec reset
  baseline restored (login + --dds)
  DDS context pushed (0 roles, 3 attributes incl. defaults, ≈106 bytes)
```

`/deepsec eval` shows the roles the database actually activated and every
reachable object with the grant behind it (`--verbose` appends the raw rows,
`--contexts` the context definitions, `--explain` an LLM narrative — see
[USERGUIDE-DDS.md](USERGUIDE-DDS.md#evaluating-effective-access-deepsec-eval)).

**Prompt and status bar:** the prompt shows `end_user@profile` while a
context is attached — `alice@OCI-obo ▸` — and the account after
`/deepsec clear` — `DDSLAB_APP@OCI-obo ▸`. When a session token has under 15
minutes left the status bar shows a `token ⏱ Nm` / `app ⏱ Nm` chip.

---

### /ask

[^ top](#table-of-contents)

Natural language to SQL — the generated statement is always shown and confirmed
before it runs (`[Y/n]`); WRITE/DDL confirm even under an `allow` policy, and
DESTRUCTIVE goes through `/plan approve`. Works with any configured LLM
(`[llm]` in `config.toml` + `quinsql llm-key set`).

```
/ask <question>
/ask explain this result
/ask fix this error
/ask @<skill-name> [<request>]
```

| Form | Behaviour |
|---|---|
| `/ask <question>` | Generates SQL against the schema catalog and prompts before running |
| `/ask explain this result` | Explains the last result grid (rows capped by `result_context_rows`) |
| `/ask fix this error` | Explains the last ORA error and proposes a corrected statement |
| `/ask @<skill-name> …` | Forces a specific agent skill (`/skills` lists them) |

**Examples:**

```
/ask which employees earn more than their manager
/ask now break that down by region
/ask @partition-maintenance for SALES
```

Full details: [AI Guide](USERGUIDE-AI.md)

---

### /skills

[^ top](#table-of-contents)

Lists, inspects, validates, and reloads agent skills — Markdown runbooks under
`~/.quinsql/skills/` that `/ask` activates from natural language. Read-only;
works without a model configured.

```
/skills
/skills show <name>
/skills validate [<name>]
/skills reload
```

| Option | Description |
|---|---|
| _(none)_ | List every skill with its ✔/⚠ status and `allowed-tools` |
| `show <name>` | Frontmatter, files by folder, first 40 body lines, issues |
| `validate [<name>]` | Full validation report (all skills, or one) |
| `reload` | Re-read the skills directory (clears the cached catalog) |

**Examples:**

```
/skills
/skills show partition-maintenance
/skills validate
```

Headless mirrors for CI: `quinsql skills list|show|validate`. Full details:
[AI Guide → Agent Skills](USERGUIDE-AI.md#agent-skills)

---

### /schedule

[^ top](#table-of-contents)

Manages scheduled jobs — `.sql` scripts run by the **operating system's own
scheduler** (systemd user timers on Linux, launchd on macOS, Task Scheduler
on Windows).  No QuinSQL daemon is needed: at each fire time the OS launches
`quinsql job <ID>`, which runs the script through the normal QuinSQL
pipeline — same policy gates, same audit journal, persistent run history in
`schedule.db`.

```
/schedule                      # same as /schedule new
/schedule new                  # open the job editor popup
/schedule list [all|enabled|disabled|<text>]
/schedule edit [<id>]          # picker when no id is given; Save enables the job
/schedule run <id>             # run the script now, interactively (a failed run's first error lands in /schedule history)
/schedule cancel <id>          # stop the run in progress
/schedule enable <id>          # register/enable the OS timer
/schedule disable <id>         # pause the OS timer
/schedule delete <id>          # remove the job (run history is kept)
/schedule history <id> [n]     # last n runs (default 10)
/schedule smtp-password        # store the [smtp] password in credentials.enc
```

Job ids look like `j-0143`.  `/schedule list` shows STATE (`enabled`,
`disabled`, `orphan`, `partial`, `running`, `pending`, `creds missing`),
the next local fire time, and the last run's result.  An `orphan` state means
the OS registration is gone (e.g. the binary moved) — `/schedule enable`
repairs it.

#### The job popup (`/schedule new` / `/schedule edit`)

Fields, in Tab order:

| Field | Editing |
|---|---|
| `SCRIPT` | Path to a `.sql` file (`~` expanded; relative paths are anchored to the current directory).  A `recent:` row offers the last-used scripts — ←→ to choose, Enter to pick |
| `RUNS AS` | Saved-profile selector: ←→ cycles profiles (defaults to the connected one).  Shows `user@profile · <policy>` |
| `START DATE` | First eligible day, `YYYY-MM-DD` |
| `TIMES` | `HH:MM` chips.  Type a time + Enter (or `+ add`) to add; ↑↓←→ select a chip, Enter/Backspace/Delete removes it.  At least one required |
| `RECURRENCE` | `once` / `daily` / `weekly` / `monthly` — ←→ or Space to switch.  `weekly` reveals a `mon`…`sun` day row (Space toggles); `monthly` reveals `days of month:` |
| `MAX RUNTIME` | `HH:MM`, `30m`, `2h`, or bare minutes.  Empty = unlimited.  A job that exceeds it ends `cancelled (timeout)` |
| `NOTIFICATION` | `[x] on error` / `[x] on completion` toggles (Space), a comma-separated e-mail list, and `[ send test email ]`.  Requires `[smtp]` in config.toml + `/schedule smtp-password` — otherwise the section shows `smtp not configured` |
| `NEXT RUNS` | Read-only preview of the next fire times in the local zone |

`Tab` / `Shift+Tab` move between fields and on to the footer buttons
`Create Job (Enter)` / `Save Job (Enter)` and `Cancel (Esc)`; `Esc` (or
`Ctrl+C`) cancels from anywhere.  The text cursor appears only in editable
fields; chips and buttons show focus by highlight.  Validation errors appear
in red on the offending field's label row and clear as soon as you edit it.
Saving a job — new or edited — always enables it and registers the OS
timer; use `/schedule disable` to pause.

#### One scheduler, many users and databases

Every job carries its **own connection profile** — the `RUNS AS` field lists
all saved profiles, not just the one you are connected to — so a single
QuinSQL installation can drive jobs across different users, PDBs and
instances from the same `/schedule` list:

```
j-0101  nightly_stats.sql      hr@PROD_HR        daily 02:00
j-0102  purge_audit.sql        auditadm@PROD_SEC daily 02:00
j-0103  refresh_mviews.sql     app@DEV_PDB1      weekly mon,thu 06:30
```

- Each job runs as its own `quinsql job <ID>` process under that job's
  profile, with that profile's credentials, policy gates and audit trail.
  Nothing is shared between jobs — the interactive session's connection is
  not involved.
- Jobs for **different** profiles (or different scripts) fire independently
  and may run **at the same time**; the overlap guard is per job, so only a
  second instance of the *same* job is skipped (`previous run still active`)
  while the previous run is still going.
- Passwords are stored per profile in `credentials.enc` when the job is
  saved. If your interactive credentials live in the OS keychain, changing a
  profile's password means re-saving the jobs that use it
  (`/schedule edit` → Save) so the file store is refreshed; with the
  encrypted-file credential store both share the same entry.
- `/schedule list` shows `user@profile` for each job; `/schedule history`
  and the per-run logs are kept per job.

#### Behaviour details

- **Times are local wall-clock** on the machine the job runs on — a `02:00`
  job fires at 02:00 local, DST-aware.
- **`once` jobs**: the popup refuses a `once` job whose date and times are
  all already in the past (`that time has already passed`).  After the last
  time of the day has run, the job is retired (OS registration removed, job
  disabled); its run history stays in `/schedule history`.
- **Unattended policy**: scheduled runs never prompt.  A statement that the
  profile's policy would gate on (confirm / plan-approval) is *parked*: the
  run stops, ends `pending_approval`, and the job auto-disables.
  `/schedule run <id>` runs the script interactively — prompts are answered
  at the keyboard — and a successful run re-enables the job.
- **Credentials**: saving a job copies the selected profile's DB password
  (and wallet password, if any) into `credentials.enc` — the runner never
  touches the OS keyring, which may be locked when the timer fires.
  Interactive sessions are unaffected.
- **`/schedule cancel`** is staged: first it asks the runner to cancel
  (reported as `cancelled (user)` within seconds); if the run is still alive
  ~10 s later it issues `ALTER SYSTEM DISCONNECT SESSION` through the normal
  gated pipeline, then ~10 s after that kills the runner process.  Worst case
  is about 25 s to report; on Windows the last stage is always a hard kill.
- **Linux/systemd**: enable lingering so user timers fire while logged out —
  `loginctl enable-linger <user>`.  Runner output goes to the systemd
  journal, not a TTY: `journalctl --user -u native-cron-quinsql-jN-t0`
  (native-cron writes one unit per job time; its `StandardOutput` handling
  redirects to the journal — check there when a runner misbehaves).
  Per-run logs are also kept in `~/.quinsql/schedule/logs/`.
- **Windows**: tasks are registered with the S4U logon type (`schtasks /np`)
  so they fire whether or not you are logged on.  Windows only lets
  administrators create such tasks, so **run QuinSQL from a terminal started
  as Administrator** whenever you create, edit or enable a job — otherwise
  Save fails with `OS registration failed: … ERROR: Access is denied.` (a
  new job is not created; an edited or imported job keeps its stored
  definition and can be enabled later from an elevated session).  Listing
  jobs, viewing history and `/schedule run` do not need elevation.
  **macOS**: jobs are `launchd` user agents.

---

### /quit

[^ top](#table-of-contents)

Exits the QuinSQL TUI cleanly.

```
/quit
/exit
/q
```

Keyboard equivalent: `Ctrl+D`.

#### Quitting with uncommitted changes

Every exit path (`/quit`, `/exit`, `Ctrl+D`, typed `EXIT`/`QUIT`, a script
`EXIT` after the `y` confirmation, `/connect`) funnels through the same
transaction check. If the session is clean, QuinSQL quits immediately. If DML
or PL/SQL left an open transaction, the `[transaction] exit` setting in
`config.toml` decides:

```toml
[transaction]
exit = "ask"        # "ask" | "commit" | "rollback"  (default: "ask")
```

- **`ask`** (default) — prints
  `Uncommitted changes — commit (c), rollback (r), or cancel (Esc)?` and waits:
  `c` commits and quits, `r` rolls back and quits, `Esc` or `n` cancels and
  keeps you in the session.
- **`commit`** — commits silently and quits (SQL\*Plus `EXITCOMMIT ON`
  behaviour).
- **`rollback`** — rolls back silently and quits.

An explicit `EXIT … COMMIT` / `EXIT … ROLLBACK` always wins — the keyword is
honoured without prompting regardless of the setting. A failed commit or
rollback is reported in the scrollback and the session stays open so you can
retry or choose differently.

The status bar shows a small `txn` badge while the session holds an open
transaction. Headless mode (`quinsql exec` / `file` / `job`) never prompts —
it follows `SET EXITCOMMIT` (default ON) and `EXIT … COMMIT|ROLLBACK`; see
*Transactions and EXIT* in `USERGUIDE-CLI.md`.
