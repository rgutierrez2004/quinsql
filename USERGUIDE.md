# QuinSQL User Guide

**QuinSQL** is a modern, single-binary workbench for Oracle Databases — a fast, feature-rich
alternative for SQL\*Plus and SQLcl with no JVM, no Oracle Client required.

---

## Table of Contents

- [Overview](#overview)
- [Platform Support](#platform-support)
- [Installation and First-Time Setup](#installation-and-first-time-setup)
  - [Download](#download)
  - [First-time setup wizard](#first-time-setup-wizard)
  - [Thick mode (optional)](#thick-mode-optional)
- [Connection Profiles](#connection-profiles)
  - [Saving a profile](#saving-a-profile)
  - [Connecting](#connecting)
  - [External identity profiles (OCI IAM, Entra ID, LDAP, AD)](#external-identity-profiles-oci-iam-entra-id-ldap-ad)
  - [Deleting a profile](#deleting-a-profile)
- [Modes of Operation](#modes-of-operation)
- [Administration](#administration)
  - [Admin password](#admin-password)
  - [Export and import](#export-and-import)
- [Further Reading](#further-reading)

---

## Overview

[^ top](#table-of-contents)

QuinSQL is a command-line Oracle database tool designed for DBAs, developers, and data engineers.
It runs as a single native binary with no additional runtimes.

**Key capabilities:**

- **Interactive REPL** — full-screen terminal UI with multi-line SQL editing, syntax highlighting,
  and schema-aware autocompletion for tables, columns, views, synonyms, and packages.
- **Headless mode** — run a single SQL statement or a full script from the command line;
  pipe output to `jq`, `grep`, or any other tool.
- **SQL\*Plus compatibility** — existing SQL\*Plus scripts run unmodified. `SET`, `DEFINE`,
  `COLUMN`, `SPOOL`, `WHENEVER SQLERROR`, `@`, `@@`, substitution variables — all supported.
- **Data import and export** — `LOAD` and `UNLOAD` commands (SQLcl-compatible) with support
  for CSV, Excel, JSON, SQL\*Loader format, Apache Parquet, and Apache Arrow IPC.
- **Schema catalog and graph** — browse objects, relationships, and privilege chains without
  writing queries.
- **Safety policies** — classify every statement by blast-radius and require confirmation
  or approval before destructive operations execute.
- **Audit journal** — every statement is recorded with outcome, actor, and timing.
- **Schedule jobs** — run periodic `.sql` scripts by the **operating system's own
scheduler** (Linux, macOS, and Windows) and get notified on completion.
- **AI features** — `/ask` turns natural language into SQL (shown before it runs),
  explains and fixes ORA errors, and can run agent skills — Markdown runbooks in the
  Anthropic SKILL.md format. Works with any LLM or fully offline; every AI-proposed
  statement passes the same safety pipeline. See the [AI Guide](USERGUIDE-AI.md).
- **Deep Data Security** — sign in through OCI IAM, Microsoft Entra ID, LDAP or Active
  Directory and connect as that end user; `/deepsec` shows the end-user context the
  database received, changes data roles and attributes on the fly, and evaluates the
  effective access — the way to analyse and stress-test DDS policies without writing an
  application. See the [DDS Guide](USERGUIDE-DDS.md).

---

## Platform Support

[^ top](#table-of-contents)

| Platform | Architecture | Notes |
|---|---|---|
| Linux | x86-64 | Oracle Linux 9, RHEL 9, Ubuntu 22.04+|
| macOS 12+ | arm64 (Apple Silicon) | M2+ Chips |
| Windows 10 / 11 | x86-64 | Native binary; no WSL required |

**No runtime dependencies in thin mode** (the default):

- No JVM
- No Oracle Client or Instant Client
- No ODBC drivers

QuinSQL connects directly to Oracle Database using its own built-in network driver (thin mode).
An optional **thick mode** is available for environments that require Oracle Client features such as
wallets, advanced network encryption, or TNS name resolution; see [Thick mode (optional)](#thick-mode-optional).

**Supported Oracle Database versions:** 12c, 18c, 19c, 21c, 23ai, and 26ai — on-premises or in Oracle Cloud.

---

## Installation and First-Time Setup

[^ top](#table-of-contents)

### Download

Download the binary for your platform from the QuinSQL release page.
Place it somewhere on your `PATH`, for example `/usr/local/bin/quinsql` on Linux/macOS
or `C:\tools\quinsql.exe` on Windows.

Verify the installation:

```bash
quinsql --version
```

### First-time setup wizard

Run the setup wizard once after first installation to initialise the QuinSQL data directory
(history, catalog cache, audit journal, configuration):

```bash
quinsql setup
```

The wizard will:

1. Create the QuinSQL data directory (`~/.quinsql` on Linux/macOS, `%APPDATA%\quinsql` on Windows).
2. Generate a default configuration file.

### Thick mode (optional)

Thick mode requires Oracle Instant Client to be installed on the machine.
To install Instant Client through the setup wizard:

```bash
quinsql setup --accept-license
```

To switch an existing installation to thick mode, edit the configuration file and set
`connection_mode = "thick"`.

Thick mode is only needed for:

- TNS name resolution (`tnsnames.ora`)
- Oracle Wallet authentication (mTLS / ADB)
- Advanced Oracle Network compression

For most use cases, thin mode is sufficient and recommended.

### macOS: sign the binary to stop repeated Keychain prompts

QuinSQL stores profile passwords in the macOS Keychain. An **unsigned** binary
has no stable identity, so macOS treats it as an untrusted program:
each time you pick a profile you are prompted to allow Keychain access and
must enter your login Keychain password again — and **Always Allow** does not
stick, moreover this could happen each time you download a new version of the binary.

The fix is to sign the binary (or a new version of it) with a stable, local self-signed certificate so
macOS recognises it across executions:

1. Open **Keychain Access**.
2. From the top Mac menu, go to **Keychain Access > Certificate Assistant > Create a Certificate...**
3. Configure the certificate exactly like this:
   - **Name:** `QuinSQL`
   - **Identity Type:** Self Signed Root
   - **Certificate Type:** Code Signing
4. Click **Create**, then **Done**.
5. Sign the binary right after download:

   ```bash
   codesign --force --sign "QuinSQL" /path/to/quinsql
   ```

Because the binary is now signed by a static local identity on your Mac, macOS
respects the **Always Allow** button the next time you click it. This setting will also work with imported profile credentials into the macOS Keychain.

---

## Connection Profiles

[^ top](#table-of-contents)

QuinSQL stores named connection profiles so you never type a password in the command line
or shell history. Passwords are stored in the OS keychain
(macOS Keychain, Windows Credential Manager, Linux Secret Service with encrypted-file fallback).

### Saving a profile

```bash
quinsql connect-save --name <profile-name> \
                     --dsn "<host>:<port>/<service>" \
                     --user <username>
```

You will be prompted for the password interactively. The connection is tested before the profile is saved.

**Common options:**

| Flag | Description |
|---|---|
| `--name <name>` | Unique profile name used with `-p` everywhere |
| `--dsn <dsn>` | Oracle EZConnect string: `host:port/service_name` |
| `--user <user>` | Oracle username |
| `--sysdba` | Connect as SYSDBA |
| `--sysoper` | Connect as SYSOPER |
| `--wallet-path <path>` | Path to Oracle Wallet directory (for ADB / mTLS) |
| `--policy <preset>` | Safety policy preset (see below); default `global` |

**Policy presets:**

| Preset | Behaviour |
|---|---|
| `global` | Use the application-wide safety policy (default) |
| `open` | All statements execute without confirmation |
| `confirm-writes` | DML and DDL require confirmation; destructive require approval |
| `plan-approval` | Everything above WRITE requires an explicit approval step |

**Examples:**

```bash
# Standard Oracle Database connection
quinsql connect-save --name prod-hr \
                     --dsn "db.example.com:1521/HRPDB" \
                     --user HR

# Connect as SYSDBA
quinsql connect-save --name sys-admin \
                     --dsn "db.example.com:1521/HRPDB" \
                     --user SYS \
                     --sysdba \
                     --policy plan-approval

# Oracle Autonomous Database with Wallet
quinsql connect-save --name adb-prod \
                     --dsn "adb.example.com:1522/myatp_high" \
                     --user ADMIN \
                     --wallet-path ~/wallets/adb-prod
```

### Connecting

```bash
# Connect using a saved profile
quinsql connect prod-hr

# Launch the interactive profile picker
quinsql
```

When launched without a subcommand, QuinSQL displays an interactive profile picker where you can
select a saved profile with the arrow keys and press Enter.

### External identity profiles (OCI IAM, Entra ID, LDAP, AD)

A profile can authenticate the person through an identity provider or a directory instead
of a database password, and connect to an Oracle Database with Deep Data Security as that
end user. `--type` selects the provider; the rest of the settings come from a TOML file:

```bash
# OCI IAM, browser sign-in, session on behalf of the end user
quinsql connect-save --name OCI-obo --type oci --grant auth-code \
                     --dsn "tcps://db.example.com:2484/HRPDB" --config oci-iam.toml

# Active Directory: QuinSQL binds to the directory, the database knows the END USER by name
quinsql connect-save --name AD-obo --type ad --user asmith \
                     --dsn "tcps://db.example.com:2484/HRPDB" --config ad-contoso.toml
```

| `--type` | Authenticates through | Grants / flow |
|---|---|---|
| `oci` | OCI IAM identity domain | `auth-code`, `device-code`, `client-credentials` |
| `entra` | Microsoft Entra ID | `auth-code`, `device-code`, `client-credentials` |
| `ldap` | LDAP directory (OpenLDAP-style) | user or service bind |
| `ad` (`msad`) | Active Directory | user or service bind, nested and primary groups |

Every secret (client secret, pool password, directory password) is prompted once and goes
to the credential store; the identity provider and the directory are verified before the
profile is saved. Annotated TOML examples are in `examples/idp-config/`. The
[DDS Guide](USERGUIDE-DDS.md) covers the data access patterns, the `/deepsec` command and
the sign-in flags (`--fresh`, `--login`, `--no-browser`).

### Deleting a profile

```bash
quinsql connect-delete prod-hr
```

This removes the profile, its stored password, catalog snapshot, and local history.

---

## Modes of Operation

[^ top](#table-of-contents)

QuinSQL has two modes. Both use the same session and execution pipeline:

| Mode | Description | Details |
|---|---|---|
| **CLI / headless** | Run a SQL statement or script from the command line; exit with a POSIX code | [CLI Guide](USERGUIDE-CLI.md) |
| **TUI / interactive** | Full-screen terminal UI; interactive REPL with completion and slash-commands | [TUI Guide](USERGUIDE-TUI.md) |

Data import and export (LOAD / UNLOAD) works in both modes:

| Reference | Description |
|---|---|
| [LOAD / UNLOAD Guide](USERGUIDE-LOAD-UNLOAD.md) | Import from CSV / Excel; export to CSV, JSON, Parquet, Arrow |

---

## Administration

[^ top](#table-of-contents)

### Admin password

QuinSQL has an optional application-level admin password that gates privileged operations
such as bulk profile deletion, audit log export, and configuration import.

```bash
# Set or change the admin password
quinsql admin-password set

# Reset the admin password (requires the current password)
quinsql admin-password reset
```

### Export and import

Export your QuinSQL configuration — profiles, history, and optionally the catalog cache and
audit journal — to a portable ZIP file:

```bash
# Minimal export (profiles + config)
quinsql export quinsql-backup.zip

# Include the schema catalog snapshot
quinsql export quinsql-backup.zip --include-catalog

# Include the full audit journal
quinsql export quinsql-backup.zip --include-audit
```

Restore from an export file on another machine or after reinstallation:

```bash
# Restore (will not overwrite existing profiles by default)
quinsql import quinsql-backup.zip

# Overwrite existing profiles
quinsql import quinsql-backup.zip --overwrite

# Restore to a specific data directory
quinsql import quinsql-backup.zip --data-dir /opt/quinsql-data
```

`quinsql export --include-schedule` also carries scheduled jobs, their
scripts and encrypted wallets; `quinsql import --scripts-dir/--wallet-dir`
controls where they land.  Likewise `--include-skills` carries agent skills
and `--skills-dir` controls where they are restored.  Jobs are created in
the TUI with `/schedule` —
see the [TUI Guide](USERGUIDE-TUI.md#schedule) and the
[CLI Guide](USERGUIDE-CLI.md#job) for details.

---

## Further Reading

[^ top](#table-of-contents)

| Guide | Contents |
|---|---|
| [CLI Guide](USERGUIDE-CLI.md) | Headless mode, `exec`, `file`, `job` (scheduler runner), output formats, piping |
| [TUI Guide](USERGUIDE-TUI.md) | Interactive REPL, slash-commands, `/schedule` jobs, scroll mode, SQL*Plus compat |
| [AI Guide](USERGUIDE-AI.md) | `/ask`, ORA-error explain and fix, agent skills, LLM configuration |
| [LOAD / UNLOAD Guide](USERGUIDE-LOAD-UNLOAD.md) | Data import/export, Parquet, Arrow, all format options |
| [DDS Guide](USERGUIDE-DDS.md) | Oracle Deep Data Security: data access patterns, OCI IAM / Entra ID / LDAP / AD profiles, `/deepsec` |
