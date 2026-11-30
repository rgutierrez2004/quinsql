# QuinSQL — Microsoft Entra ID + Deep Data Security: Manual Test Guide

**Scope:** manual, end-to-end tests of the QUINSQL-IDP-DDS feature with
**Microsoft Entra ID** against a lab database. This file is the *tester's* view:
what must exist before a test, the exact commands, and the exact expected
result.

The lab is **self-contained**: everything the tests need in the database is
created by the scripts under `examples/dds-lab/` ([Lab scripts](#lab-scripts)). No other lab, schema or
script is required or referenced. Everything runs through `quinsql`.

This guide covers the **Entra-bound PDB only** — one PDB per identity provider
is the lab layout.

**Environment** (This lab assumes that you have access to an Oracle AI Database 26ai (23.26.4) and a Microsoft Entra ID tenancy)

| Item | Value |
|---|---|
| Database | Oracle AI Database 23.26.4.0.0 (26ai), PDB `ORCLENTRA`, host `<db_host>` — the `single-token` on-behalf-of form requires ≥ 23.26.4 |
| TCPS listener | `tcps://<db_host>:2484/ORCLENTRA` (IAM logon only works with TCPS) |
| Plain listener | `<db_host>:1521/ORCLENTRA` (metadata profile only) |
| DBA access | local profile `ORCLENTRA-system` (`SYSTEM` on `<db_host>:1521/ORCLENTRA`) — every lab script runs with `quinsql file <script> -p ORCLENTRA-system` |
| Server certificate | self-signed leaf `CN=<db_host>` → clients need `--wallet-path ~/.quinsql/wallets/<db_host>` containing `ewallet.pem` ([Client machine](#client-machine)) |
| Lab schema | `DDSLAB` — created by the scripts, owns the test tables, policies and the end-user context |
| Entra tenant / app | tenant `<tenant_id>`, client `<client_id>`, end user `mary@<my_company>.onmicrosoft.com`, app roles `DDS_WEST` (mary), `DDS_ALL` |
| Lab data | `DDSLAB.CUSTOMERS` 12 rows (WEST 5, EAST 4, NORTH 3; `SENSITIVITY` RESTRICTED on 2 WEST + 1 EAST + 1 NORTH, rest PUBLIC), `ORDERS` 20 rows (WEST 7: 4 with `amount <= 5000`, 3 above; EAST 7, NORTH 6), `PRODUCTS` 6 rows |

Every scenario ends with a result box: `☐ pass  ☐ fail — note:`. Tick one and
note anything unexpected; that is the whole test record.

## Contents

- [Access patterns and the profile setting](#access-patterns-and-the-profile-setting)
- [Prerequisites](#prerequisites)
  - [Database connection forms](#database-connection-forms)
  - [Lab scripts](#lab-scripts)
  - [Client machine](#client-machine)
  - [Identity provider registrations](#identity-provider-registrations)
  - [Profiles used by the scenarios](#profiles-used-by-the-scenarios)
  - [Sign-in reuse and the connect flags](#sign-in-reuse-and-the-connect-flags)
- [Entra ID scenarios](#entra-id-scenarios)
  - [Step 0 database setup](#entra-step-0-database-setup)
  - [Scenario 0 profile creation and validation](#entra-scenario-0-profile-creation-and-validation)
  - [Scenario 1 testing connect profile](#entra-scenario-1-testing-connect-profile)
  - [Scenario A direct-user](#entra-scenario-a-direct-user)
  - [Scenario B direct-app](#entra-scenario-b-direct-app)
  - [Scenario C on-behalf-of with application identity](#entra-scenario-c-on-behalf-of-with-application-identity)
  - [Scenario C2 on-behalf-of two-token](#entra-scenario-c2-on-behalf-of-two-token)
  - [Scenario D on-behalf-of with password pool user](#entra-scenario-d-on-behalf-of-with-password-pool-user)
  - [Scenario E on-behalf-of with IAM pool user](#entra-scenario-e-on-behalf-of-with-iam-pool-user)
  - [Scenario F in-app-context](#entra-scenario-f-in-app-context)
  - [Scenario G headless](#entra-scenario-g-headless)
  - [Scenario H TLS trust](#entra-scenario-h-tls-trust)

---

## Access patterns and the profile setting

Oracle documents four data-access patterns (DDS guide). QuinSQL selects
the pattern per profile with `[database] access` in the IdP config file
(`examples/idp-config/*.toml`). **Each value is a distinct mode**; Application accesses and
End users operate differ only on the database side, but the tester must know which one is
under test, so they are separate values.

| DDS guide pattern | `[database] access` | DB session opened with | End user in the security context | `/deepsec` |
|---|---|---|---|---|
| End users connect directly | `"direct-user"` | the **user's** token | built by the DB from the token (`roles`/`group` claim) — no payload can be attached (`ORA-46086`) | `euc`, `eval` only |
| Applications / AI agents connect directly | `"direct-app"` | the **app's** client-credentials token | the application identity itself — there is no end user | `set`/`unset` push an application-only context (`data_roles`, `attributes`) |
| Application accesses the DB **on behalf of** end users | `"on-behalf-of"` | app token (→ `APPLICATION IDENTITY`) **or** pool account when `pool_user` is set | the authenticated end user; `database_access_token` is the OBO token (`sub` = end user) — roles come from it (`single-token`) or from the `end_user_token` (`two-token`) | full (`set/unset/reset/clear`) |
| End users operate **in the context of** an application | `"in-app-context"` | same as Application accesses | `database_access_token` = client-credentials (`sub` = application); the end user's roles come from the `end_user_token` | full |

The application identity's **enabled** roles are
active in every pattern and its granted roles are requestable — "data
access based entirely on end-user authorization" is a configuration
consequence, not a database enforcement (the application identity is
resolved from the token's `appid`).

Grant flag per pattern: `direct-user`, `on-behalf-of`, `in-app-context` need an
end-user login (`--grant auth-code | device-code`); `direct-app` needs
`--grant client-credentials` (QuinSQL *is* the application). `access` is
required — there is no default.

---

## Prerequisites

### Database connection forms

Source: DDS guide, *Configure the Database for IAM Integration → Set Up IAM
Integration for Application-Mediated Connections*
(<https://docs.oracle.com/en/database/oracle/oracle-database/26/ddscg/configure-database-iam-integration.html>).

> The connecting principal (a connection pool user account or the application
> identity) must hold both the `CREATE SESSION` and `CREATE END USER SECURITY
> CONTEXT` privileges. Without the latter privilege, the database server
> rejects any attempt to attach an end-user security context payload to the
> session.

The guide gives three ways to establish that connection. **All three are
covered** in this lab; each has its own script and its own scenario.

**Option a — password-authenticated connection pool user** (`05_pool_account.sql`, scenario D)

```sql
CREATE USER ddslab_pool IDENTIFIED BY <password>;
GRANT CREATE SESSION TO ddslab_pool;
GRANT CREATE END USER SECURITY CONTEXT TO ddslab_pool;
```
Session opened with username/password; `SESSION_USER = DDSLAB_POOL` until the
end-user context is attached. Works for both IdPs.

**Option b — IAM-authenticated connection pool user** (`05b_iam_pool_account.sql`, scenario E, Entra only)

```sql
CREATE USER ddslab_app_user IDENTIFIED GLOBALLY AS 'AZURE_CLIENT_ID=<client id>';
GRANT CREATE SESSION TO ddslab_app_user;
GRANT CREATE END USER SECURITY CONTEXT TO ddslab_app_user;
```
Session opened with the app's client-credentials token; the token's client ID
resolves to this **global schema**, so `SESSION_USER = DDSLAB_APP_USER`. The
doc states this form is *supported only for Microsoft Entra ID*.

**Option c — application identity-based connection** (`04_application_identity.sql`, scenarios B, C, F)

```sql
CREATE APPLICATION IDENTITY ddslab_app MAPPED TO 'AZURE_CLIENT_ID=<client id>';   -- OCI: IAM_OAUTH_CLIENT_ID=
CREATE ROLE ddslab_app_db_role;
GRANT CREATE SESSION TO ddslab_app_db_role;
GRANT CREATE END USER SECURITY CONTEXT TO ddslab_app_db_role;
CREATE DATA ROLE ddslab_app_logon_role;
GRANT ddslab_app_db_role TO ddslab_app_logon_role;
GRANT DATA ROLE ddslab_app_logon_role TO ddslab_app;
```
> The database validates the token and first looks for a global schema mapped
> to the token's subject (the application's client ID). If no mapped schema
> exists, the database resolves the subject to the mapped application identity
> and creates a schema-less lightweight session for it.

Session opened with the app token; `SESSION_USER = XS$NULL`; the app identity's
enabled data roles (`DDSLAB_APP_LOGON_ROLE`) are active in the session.

**b and c are mutually exclusive at run time.** Both are keyed by the same
client ID and the database checks the global schema (b) *first*. While
`DDSLAB_APP_USER` exists, every token logon lands in it and option c is never
reached. Scenario E therefore creates it at its start and drops it at its end,
and `08_verify.sql` always prints which form is active (`Token logon form`).

### Lab scripts

All scripts run as `SYSTEM` with `quinsql file <script> [args] -p ORCLENTRA-system`,
are re-runnable (they drop/recreate what they own) and print what they did.
`lab_env.dbsrv26.sql` holds this lab's IdP identifiers (no secrets);
`lab_env.sql` is the publishable template.

Two kinds of values enter a session's security context and they trust
different actors: **data roles are IdP-asserted** — the database activates the
data roles the token's signed group/role claims map to, and the application
cannot add one that is not granted to its application identity (`ORA-52600`);
**attributes are application-asserted** — the DBA fixes the attribute
vocabulary and defaults in the `END USER CONTEXT` JSON schema (`06`), the
application supplies the values per session, and every default is the empty
string so an attribute that is not pushed never grants anything. Note the
database caches the end-user security context server-side for 60 minutes of
inactivity per token and *merges* pushes into it, so QuinSQL always pushes
the complete attribute document.

| Script | What it does | Arguments |
|---|---|---|
| `08_verify.sql` | **Start here.** Read-only, 6 lines: identity provider the PDB is bound to, lab schema+data, lab objects (and which IdP they were built for), token logon form (b or c), other labs, and the **next step**. | none |
| `00_remove_other_labs.sql` | Drops `ADV5*`/`ADV6*` objects of the python labs (their IdP mappings collide with this lab — `ORA-52510`). Lists them, then asks you to type `DROP`. | none |
| `01_idp_switch.sql` | Binds the PDB to one IdP: `IDENTITY_PROVIDER_TYPE` + `_CONFIG`. For OCI it checks (never creates) the `SYS` credential `OCI_IAM_DOMAIN_DB_CRED$` and prints the template if missing. | `<env> entra\|oci` |
| `02_schema.sql` | schema `DDSLAB`, tables `CUSTOMERS`/`ORDERS`/`PRODUCTS`, seed data. **Rerunning it drops the data grants on the tables — run `07` again afterwards** | none |
| `03_direct_user_logon.sql` | data roles `DDSLAB_SALESREP_ROLE` ← `DDS_WEST`, `DDSLAB_SALESMGR_ROLE` ← `DDS_ALL` (IdP-mapped), DB role `DDSLAB_USER_DB_ROLE` (`CREATE SESSION`) granted to both | `<env> entra\|oci` |
| `04_application_identity.sql` | option c: `DDSLAB_APP`, `DDSLAB_APP_DB_ROLE`, `DDSLAB_APP_LOGON_ROLE` (enabled), `DDSLAB_CATALOG_ROLE` (disabled). The two local data roles are dropped and re-created (`OR REPLACE` is refused once granted to an application identity), which drops `CATALOG_PROD_ACCESS`; the script re-creates that grant itself when `PRODUCTS` exists, so a rerun of `04` alone is safe | `<env> entra\|oci` |
| `05_pool_account.sql` | option a: `DDSLAB_POOL` — prompts for its password (lab value: `DdsLab#2026`) | none |
| `05b_iam_pool_account.sql` | option b: creates / drops `DDSLAB_APP_USER` (Entra only) | `<env> create\|drop` |
| `06_end_user_context.sql` | `END USER CONTEXT DDSLAB.LAB_CTX` (`department`, `network_zone`, `clearance`: string, default `''`; `max_amount`: integer, default `0`; `limits`: object `{region: string '', max: integer 0}` — the three attribute types the definition grammar accepts) + its data grant `LAB_CTX_ATTR_ACCESS` to `DDSLAB_SALESREP_ROLE`, `DDSLAB_SALESMGR_ROLE` and `DDSLAB_APP_LOGON_ROLE` (so a `direct-app` session can push and read attributes — application-only form; `04` re-creates the grant after dropping the logon role) | none |
| `07_policies.sql` | 9 data grants (10 policies with `06`'s attribute grant): SALESREP = WEST `PUBLIC` rows, `DEAL_VALUE` masked; SALESMGR = all rows; `PRODUCTS` via `DDSLAB_CATALOG_ROLE` (all rows) and via `DDSLAB_APP_LOGON_ROLE` limited to `list_price <= max_amount` (`APP_PROD_BUDGET` — the direct-app demo: the application pushes its own budget attribute, default `0` → no rows; scenario B step 5). The SALESREP grants widen with attributes: `network_zone='CORP'` adds the RESTRICTED rows, `department='FINANCE'` unmasks `DEAL_VALUE`, `clearance='L2'` adds orders above 5000, `max_amount` (integer) adds WEST orders up to that amount, `limits.region`/`limits.max` (nested object) adds that region's PUBLIC customers up to that deal value (scenario C step 4b) | none |
| `09_directory_end_user.sql` | **optional, AD/LDAP scenarios only**: `END USER ASMITH` (no password); local `DDSLAB_AD_EMPLOYEE_ROLE` granted **to the END USER** (active without a request, not held by `DDSLAB_APP`) with `AD_EMP_PROD_ACCESS` (all of `products`); local DISABLED `DDSLAB_AD_WEST_ROLE` granted to `DDSLAB_APP` with 3 `AD_WEST_*` grants (customers WEST / `DEAL_VALUE` on `department='FINANCE'` / `LAB_CTX` attribute access). Only local roles can be granted to an END USER — an IdP-mapped role (`03`'s `MAPPED TO`) is refused with `ORA-52512`. `08` reports it on its own line; re-runnable (roles dropped + re-created with their grants) | none |
| `99_teardown.sql` | drops everything 02–07 and 09 created; IdP parameters untouched | none |

Rerun safety: `03`, `05`, `06` and `07` can be rerun on their own at any time
(`OR REPLACE`, or plain users). `02` and `04` are the destructive reruns —
`02` must be followed by `07`; `04` repairs its own damage. If `08` prints
`policies missing (…, absent: <names>) -> run 07_policies.sql`, that is the
whole fix; the full `99` + `02..07` rebuild is only for a partial lab.

**One PDB per IdP.** This lab binds `ORCLENTRA` to Microsoft Entra ID
permanently. Nothing ever switches the binding on this PDB; always run `01`
with the `entra` argument here.

**Build the lab (first time)** — from `examples/dds-lab`:

```bash
quinsql file 08_verify.sql -p ORCLENTRA-system                            # read "Next step"
quinsql file 00_remove_other_labs.sql -p ORCLENTRA-system                 # only if 08 says "Other labs: ... present"
quinsql file 01_idp_switch.sql lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql file 02_schema.sql -p ORCLENTRA-system
quinsql file 03_direct_user_logon.sql lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql file 04_application_identity.sql lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql file 05_pool_account.sql -p ORCLENTRA-system                      # type DdsLab#2026
quinsql file 06_end_user_context.sql -p ORCLENTRA-system
quinsql file 07_policies.sql -p ORCLENTRA-system
quinsql file 08_verify.sql -p ORCLENTRA-system
```

Expected last `08` output:

```
Identity provider  : ENTRA  (IDENTITY_PROVIDER_TYPE = AZURE_AD)
Lab schema + data  : present  (DDSLAB: 12 customers, 20 orders, 6 products)
Lab objects        : complete, built for ENTRA  (4 data roles, app identity, pool user, context, 10 policies)
Token logon form   : option c  (application identity DDSLAB_APP; DDSLAB_APP_USER absent)
Other labs         : none
Next step          : ready for ENTRA tests.
```

Whatever `08` prints under `Next step` is the only thing to do; if it says
`partial`, run `99` and rebuild from `02`.

### Client machine

| Item | How |
|---|---|
| Server certificate for TCPS | `mkdir -p ~/.quinsql/wallets/<db_host> && openssl s_client -connect <db_host>:2484 -showcerts </dev/null 2>/dev/null \| openssl x509 -outform PEM > ~/.quinsql/wallets/<db_host>/ewallet.pem` |
| Metadata profile | `quinsql connect-save --name ORCLENTRA-system --dsn <db_host>:1521/ORCLENTRA --user system` (password stored). Every external profile names it (`metadata_profile = "ORCLENTRA-system"`). |
| Browser (auth-code) | any; the loopback callback is `http://localhost:8765/callback` |
| IdP config file | `config/entra-id.toml`, copied from `examples/idp-config/`, with `client_secret` filled in and `user_scope = "<client_id>/sessions:scope:connect"` under `[idp]` (GUID form — `api://…` signs in but fails silent renewal with `AADSTS90009`; required for `on-behalf-of`, optional for `in-app-context` — without it the `end_user_token` carries the database audience and `connect-save` warns). The `[database] access` line is changed per profile ([Profiles used by the scenarios](#profiles-used-by-the-scenarios)). |

### Identity provider registrations

| IdP | Required settings |
|---|---|
| Entra app `<client_id>` (ENTRAWEB_App) | redirect URI `http://localhost:8765/callback`; *Allow public client flows = Yes* (device-code); client secret; API permission to the DB app scope `…/sessions:scope:connect`; **Expose an API** → scope `sessions:scope:connect` (the end user's sign-in scope; `user_scope` uses the GUID form `<client_id>/sessions:scope:connect` — not `api://…`, the refresh grant refuses it with `AADSTS90009`); app roles `DDS_WEST` (mary) and `DDS_ALL` (second test user peter) **on this registration too** — needed for `two-token` and `in-app-context` (the `end_user_token` reads `roles` from here; single-token does not) |

### Profiles used by the scenarios

| Profile | Type / `--grant` | `[database]` line in the TOML | Scenario |
|---|---|---|---|
| `ORCLENTRA-direct` | entra / `auth-code` | `access = "direct-user"` | Entra A |
| `ORCLENTRA-agent` | entra / `client-credentials` | `access = "direct-app"` | Entra B |
| `ORCLENTRA-obo` | entra / `auth-code` | `access = "on-behalf-of"` (`obo_form` default = `single-token`) | Entra C, E, G |
| `ORCLENTRA-obo2` | entra / `auth-code` | `access = "on-behalf-of"` + `obo_form = "two-token"` | Entra C2 |
| `ORCLENTRA-obo-pool` | entra / `device-code` | `access = "on-behalf-of"` + `pool_user = "ddslab_pool"` | Entra D |
| `ORCLENTRA-inapp` | entra / `auth-code` | `access = "in-app-context"` | Entra F |

The profiles are created in Entra scenario 0 (the `connect-save` validation
is itself under test there).

### Sign-in reuse and the connect flags

`quinsql connect <profile>` reuses the cached sign-in while it has at least
15 minutes left (`Using cached sign-in for mary, expires in Ns`), renews it
silently through the refresh token below that (`Refreshing sign-in…`), and
only opens the browser / prints a device code when neither is possible. For
a normal session that is what you want; for demonstrating the identity
provider login it is not — the browser would almost never appear. Both
`connect` and the REPL's `/connect` therefore take the same three flags as
`connect-test`:

| Flag | Effect |
|---|---|
| `--fresh` | Ignore the cached tokens and the refresh token: a new interactive sign-in (browser or device code) and a new application token. If the browser still has an IdP session the sign-in may complete by SSO without a credential prompt |
| `--login` | `--fresh` plus `prompt=login`: the IdP shows its credential page even when SSO is alive. Use this to demo the login or to sign in as another user |
| `--no-browser` | Do not open a browser; print the URL (auth-code) or the device code instead. The auth-code grant still finishes on the loopback callback `http://localhost:8765/callback`, so over SSH forward the port (`ssh -L 8765:localhost:8765`) or use a device-code profile |

```bash
quinsql connect ORCLENTRA-obo --login        # demo: full IdP login every time
```
```sql
/connect ORCLENTRA-obo --fresh               # inside the REPL: re-authenticate, keep /deepsec edits
```

The flags apply to that one sign-in only; a later `/connect` without flags
goes back to reusing the cache. On a local profile they are ignored with a
notice (`--login ignored: profile 'X' is a local profile`). `/deepsec reset`
and the push path still renew silently — the flags never change that.

---

## Entra ID scenarios

Commands in `bash` blocks are typed in the shell; commands in `sql` blocks are
typed inside the QuinSQL TUI. Compare with the **Expect** block, then move on.
Every scenario starts with a **Needs** line (the lab scripts it depends on) and
a **Pre-check**; if `08_verify.sql` does not print what the pre-check expects,
go back to step 0 — do not start the scenario.

### Entra step 0 database setup

Scenario 0 already needs the pool account (`connect-save` logs on as
`DDSLAB_POOL` to verify its password), so the whole lab is built first. From the
repository root:

```bash
cd examples/dds-lab
quinsql file 08_verify.sql -p ORCLENTRA-system
```

- If it prints `Next step : ready for ENTRA tests.` → nothing to do, go to scenario 0.
- If it prints `Other labs : … present` → run `quinsql file 00_remove_other_labs.sql -p ORCLENTRA-system` first (type `DROP`), then continue below.
- Otherwise run the full build:

```bash
quinsql file 01_idp_switch.sql lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql file 02_schema.sql -p ORCLENTRA-system
quinsql file 03_direct_user_logon.sql lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql file 04_application_identity.sql lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql file 05_pool_account.sql -p ORCLENTRA-system                 # type DdsLab#2026
quinsql file 06_end_user_context.sql -p ORCLENTRA-system
quinsql file 07_policies.sql -p ORCLENTRA-system
quinsql file 08_verify.sql -p ORCLENTRA-system
cd ../..
```
Expect the last command to print:
```
Identity provider  : ENTRA  (IDENTITY_PROVIDER_TYPE = AZURE_AD)
Lab schema + data  : present  (DDSLAB: 12 customers, 20 orders, 6 products)
Lab objects        : complete, built for ENTRA  (4 data roles, app identity, pool user, context, 10 policies)
Token logon form   : option c  (application identity DDSLAB_APP; DDSLAB_APP_USER absent)
Other labs         : none
Next step          : ready for ENTRA tests.
```

The build creates the complete lab; the scenarios can then be run in any order.
The **Needs:** line at the top of each scenario lists which of these scripts it
depends on — it is there to trace a failure to the right script, not an
instruction to run only those.

### Entra scenario 0 profile creation and validation

**Needs:** step 0 complete (`05_pool_account.sql` for the `ORCLENTRA-obo-pool` save).

Purpose: `connect-save` refuses a bad profile before anything is stored, and
creates the six `ORCLENTRA-*` profiles.

**Step 1 — save without a wallet**

```bash
quinsql connect-save --name tmp-nowallet --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --config config/entra-id.toml
```
Expect (exit code 1):
```
TLS <db_host>:2484… failed
connection failed: server certificate for <db_host>:2484 is not trusted (CN=<db_host>, issuer self-signed) — pass --wallet-path <dir> containing the server/CA certificate as ewallet.pem, or install the CA in the OS trust store
```

**Step 2 — nothing was saved**

```bash
quinsql connect-list
```
Expect: no `tmp-nowallet` in the list.

**Step 3 — plain (non-TCPS) listener**

```bash
quinsql connect-save --name tmp-plain --type entra --grant auth-code \
  --dsn <db_host>:1521/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml
```
Expect:
```
external profiles require a TCPS connect string tcps://host:port/service (token logon is TLS-only)
```

**Step 4 — unknown metadata profile**

```bash
sed 's/metadata_profile = "ORCLENTRA-system"/metadata_profile = "NOPE"/' config/entra-id.toml > /tmp/meta.toml
quinsql connect-save --name tmp-meta --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config /tmp/meta.toml
```
Expect:
```
metadata_profile 'NOPE' must exist and be a local profile
```

**Step 5 — wrong tenant**

```bash
sed 's/^tenant_id *= *".*"/tenant_id = "00000000-0000-0000-0000-000000000000"/' config/entra-id.toml > /tmp/idp.toml
quinsql connect-save --name tmp-idp --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config /tmp/idp.toml
```
Expect:
```
TLS <db_host>:2484… ok
Metadata profile ORCLENTRA-system… ok (Oracle 23.26.4.0.0, DDS dictionary 7 views)
IdP entra… failed
identity provider discovery failed (https://login.microsoftonline.com/00000000-0000-0000-0000-000000000000/v2.0/.well-known/openid-configuration): …
```

**Step 6 — missing `--grant`**

```bash
quinsql connect-save --name tmp --type entra \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml
```
Expect:
```
--grant is required for oci/entra profiles
```

**Step 7 — grant / access mismatch** (`config/entra-id.toml` still has `access = "on-behalf-of"`)

```bash
quinsql connect-save --name tmp --type entra --grant client-credentials \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml
```
Expect:
```
--grant client-credentials has no end user; it requires [database] access = "direct-app"
```

**Step 8 — typo in a key**

```bash
sed 's/^client_id/clientid/' config/entra-id.toml > /tmp/typo.toml
quinsql connect-save --name tmp --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config /tmp/typo.toml
```
Expect: a TOML error naming `clientid` and its line number.

**Step 9 — create the six profiles.** Edit `config/entra-id.toml` between
saves so `[database]` holds the line shown; `[idp] user_scope` stays in
place for every save (it is required for the two mediated patterns and
only warned-ignored for `direct-user`/`direct-app`). `--wallet-path`
prompts for a wallet password — press Enter.

```bash
# access = "direct-user"
quinsql connect-save --name ORCLENTRA-direct --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml

# access = "direct-app"
quinsql connect-save --name ORCLENTRA-agent --type entra --grant client-credentials \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml

# access = "on-behalf-of"            (obo_form absent → single-token)
quinsql connect-save --name ORCLENTRA-obo --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml

# access = "on-behalf-of"  +  obo_form = "two-token"
quinsql connect-save --name ORCLENTRA-obo2 --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml

# access = "on-behalf-of"  +  pool_user = "ddslab_pool"
quinsql connect-save --name ORCLENTRA-obo-pool --type entra --grant device-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml

# access = "in-app-context"
quinsql connect-save --name ORCLENTRA-inapp --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config config/entra-id.toml
```
Expect for each (the `Pool account` line only for `ORCLENTRA-obo-pool`, after its
`Password for ddslab_pool@…:` prompt — type `DdsLab#2026`):
```
Wallet password (set at download time, leave blank if none):
TLS <db_host>:2484… ok
Metadata profile ORCLENTRA-system… ok (Oracle 23.26.4.0.0, DDS dictionary 7 views)
IdP entra… ok
Pool account DDSLAB_POOL… ok
Policy: global (inherits [policy] from config.toml)
Profile 'ORCLENTRA-obo-pool' saved to /home/oracle/.quinsql/profiles.db
Secrets were moved to the credential store — you can delete config/entra-id.toml now.
```
For `ORCLENTRA-obo-pool` first type a **wrong** pool password once. Expect:
```
Pool account DDSLAB_POOL… failed
pool account ddslab_pool: invalid password
```
and no profile saved; then repeat with the right one.

**Step 10 — nothing secret on disk**

```bash
quinsql connect-list
grep -c client_secret ~/.quinsql/profiles.db
```
Expect: the six `ORCLENTRA-*` profiles with `TYPE entra`, their grant and `Access:`; `0`.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario 1 testing connect profile

**Needs:** profiles from Entra scenario 0. No database objects are used.

**Step 1 — first login**

```bash
quinsql connect-test ORCLENTRA-obo
```
Expect: a URL is printed, the browser opens, sign in as mary. Then the
access-token claims (`preferred_username = mary@<my_company>.onmicrosoft.com`,
`scp` = the client sign-in scope — the token's audience is the QuinSQL
client, not the database; `roles = [DDS_WEST]` appears once the app roles
are also defined on the client registration — see scenario C2) and the
ID-token claims. No raw token strings.

**Step 2 — cached token**

```bash
quinsql connect-test ORCLENTRA-obo
```
Expect:
```
Using cached token (expires in Nm)
```
and the same claims, no browser.

**Step 3 — fresh token (cache bypassed)**

```bash
quinsql connect-test ORCLENTRA-obo --fresh
```
Expect: the cached token is ignored. There is no `Using cached token` line,
a sign-in URL is printed, and after sign-in the claims show a new `iat` and
`uti`. The on-behalf-of exchange runs again (`Exchanging sign-in for a
database token (on behalf of)…`) instead of `Using cached on-behalf-of token`.
The printed URL carries **no** `prompt=login`, unlike step 4.

Whether Entra asks for credentials again depends on how you answered
Entra's **"Stay signed in?"** page after the previous sign-in. QuinSQL plays
no part in it:

- **Yes:** `--fresh` doesn't ask for credentials. The browser goes straight
  to the callback page, *Signed in — you can close this window and return to
  QuinSQL*, and `sid` is unchanged.
- **No:** `--fresh` shows the Entra credential page again. After you sign in,
  the token has a new `sid` and a new `iat`.

A different browser or a private window always shows the credential page.

Both outcomes pass. The step checks that `--fresh` bypasses QuinSQL's token
cache, not Entra's SSO. QuinSQL never closes the browser tab.

**Step 4 — forced credential prompt, other user**

```bash
quinsql connect-test ORCLENTRA-obo --login
```
Sign in as the `DDS_ALL` user. Expect: the Entra credential page is shown
even with SSO alive; claims show `roles = [DDS_ALL]` (once the roles are
on the client registration — scenario C2).

**Step 5 — application + OBO token**

```bash
quinsql connect-test ORCLENTRA-obo --app
```
Expect: after the user-token claims, either `Exchanging sign-in for a
database token (on behalf of)…` (new exchange) or `Using cached
on-behalf-of token` (an earlier step already cached it), then two
additional sections. The tokens are Entra **v1.0** (`ver = 1.0`). They carry
`appid`/`appidacr`, not the v2.0 `azp`, and no `idtyp`.

- `Application token (session logon):` is the client-credentials token and
  is still the session logon credential:
  - `aud` = the database Application ID URI
    (`https://<my_company>.onmicrosoft.com/<db_app_id>`)
  - `appid` = the QuinSQL client `<client_id>`,
    with `appidacr = 1` (client secret)
  - `sub` = `oid` = the object ID of the QuinSQL client's service principal
  - no user claims (`name`, `upn`, `scp`, `amr`) and no `roles`, because no
    application roles are assigned to the client on the database
    registration
- `On-behalf-of token (database_access_token):` is mary's token for the
  database:
  - `aud` = the database Application ID URI
  - `sub` = mary's pairwise subject for the database registration. It
    differs from her `sub` in the access token above, while `oid` and `upn`
    are the same.
  - `appid` = the QuinSQL client
  - `scp = sessions:scope:connect`
  - `roles = [DDS_WEST]` (read from the *database* registration)

**Step 6 — device code**

Needs: `ORCLENTRA-obo-pool` saved with `--grant device-code` (scenario 0 step 9);
`quinsql connect-list` shows `device-code` in its grant column. A profile
saved with `auth-code` prints `Open this URL to sign in:` instead — QuinSQL
always uses the grant stored in the profile.

```bash
quinsql connect-test ORCLENTRA-obo-pool --fresh --no-browser
```
Expect (`--fresh` skips a cached sign-in, which would print
`Using cached token` and no code):
```
To sign in, open https://login.microsoft.com/device on any device and enter code  XXXXXXXXX  (valid for 15:00)

Waiting for sign-in… (Ctrl-C to cancel)
```
The URL is the one Entra returns (it may also be
`https://microsoft.com/devicelogin`). Open it in any browser and enter the
code. Entra then shows a sign-in page headed *You're signing in to
ENTRAWEB_App on another device located in <country>. If it's not you, close
this page.* with a user-name field: type `mary@<my_company>.onmicrosoft.com`,
click **Next** (an empty field gives *Enter a valid email address, phone
number, or Skype name.*), and enter mary's password. Entra then asks for
approval — *You're signing in to ENTRAWEB_App on a remote device located in
<city>, <country> using your <my_company>.onmicrosoft.com account. Do not
approve this if you: …* with the buttons **Approve** and **This wasn't me**.
Click **Approve** and close the browser tab. The CLI, still polling, then prints the claims,
followed by the on-behalf-of exchange.

**Step 7 — cancel**

```bash
quinsql connect-test ORCLENTRA-obo --fresh --no-browser
```
Do not open the printed URL; press Ctrl-C while *Waiting for sign-in…*.
Expect `cancelled`, exit code 130 (`echo $?`); running the command again
works (port released). `--no-browser` matters: if the browser still holds an
Entra session ("Stay signed in?" answered Yes), an opened browser completes
the sign-in on its own within a second and leaves nothing to cancel.

**Step 8 — timeout**

```bash
sed 's/^\[idp\]/[idp]\nlogin_timeout_secs = 20/' config/entra-id.toml > /tmp/timeout.toml
quinsql connect-save --name tmp-timeout --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> --config /tmp/timeout.toml
quinsql connect-test tmp-timeout --fresh --no-browser
```
Do not open the printed URL. Expect, after ~20 s, an error ending in
`login timed out` and a non-zero exit code — no hang. Without `--no-browser`
the step only works when the browser has no Entra session: with "Stay signed
in?" answered Yes, Entra signs mary in silently, the browser shows the
*Signed in* page and the claims are printed instead of the timeout. Then
`quinsql connect-delete tmp-timeout`.

**Step 9 — callback port in use**

```bash
python3 -m http.server 8765 >/dev/null 2>&1 &
quinsql connect-test ORCLENTRA-obo --fresh
kill %1
```
Expect: an error naming port 8765 *before* any URL or browser.

**Step 10 — back to mary**

```bash
quinsql connect-test ORCLENTRA-obo --login
```
Sign in as mary (needed by the next scenarios).

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario A direct-user

**Needs:** `01 entra`, `02`, `03 entra` (IdP-mapped data roles + `CREATE SESSION` chain), `07` (policies); profile `ORCLENTRA-direct`.

**Pre-check**
```bash
quinsql file examples/dds-lab/08_verify.sql -p ORCLENTRA-system
```
Expect: `Next step : ready for ENTRA tests.`

**Step 1 — connect**

```bash
quinsql connect ORCLENTRA-direct
```
Expect (banner line; no `(account)` suffix — the session *is* the user):
```
connected to ORCLENTRA-direct (tcps://<db_host>:2484/ORCLENTRA) as mary@<my_company>.onmicrosoft.com in N ms
```
Prompt: `mary@ORCLENTRA-direct ▸`; status bar shows the `dds` chip.

**Step 2 — who am I**

```sql
SHOW USER
SELECT SYS_CONTEXT('USERENV','SESSION_USER') su, SYS_CONTEXT('USERENV','AUTHENTICATION_METHOD') am FROM dual;
SELECT role_name FROM v$end_user_data_role;
```
Expect:
```
USER is "mary@<my_company>.onmicrosoft.com"

SU        AM
XS$NULL   TOKEN_GLOBAL

ROLE_NAME
DDSLAB_SALESREP_ROLE
```

**Step 3 — what I can see**

```sql
SELECT COUNT(*) FROM ddslab.customers;
SELECT region, sensitivity, deal_value FROM ddslab.customers;
```
Expect: `3`; three rows, all `WEST` `PUBLIC` (no attribute pushed, so the
`RESTRICTED` rows are hidden), `DEAL_VALUE` empty (masked).

**Step 4 — the context document**

```sql
/deepsec euc
```
Expect: `identity.kind = token`, `identity.name = mary@<my_company>.onmicrosoft.com`,
`profile.access = direct-user`, `session.account = null`, `data_roles = []`
(nothing pushed — the database built the context from the token).

`euc` prints two highlighted JSON documents — **end-user context**
(`profile`, `identity`, `data_roles`, `attributes`, `claims`) and
**status** (`session`, `pushed`, `dirty`, `asserted_contexts`,
`token_lifetimes`, `provenance`, `directory`). The key paths used in the
expectations below (`session.end_user`, `attributes.…`, `pushed`) name
keys in whichever document holds them.

**Step 5 — manipulation is refused**

```sql
/deepsec set data_roles+=DDSLAB_SALESMGR_ROLE
```
Expect:
```
refused: a direct end-user session cannot receive a replacement security context (ORA-46086) — use a profile with access = "on-behalf-of" or "in-app-context"
```

**Step 6 — leave**

```sql
/quit
```

**Step 7 — negative: logon privilege removed**

```bash
quinsql exec "REVOKE DDSLAB_USER_DB_ROLE FROM DDSLAB_SALESREP_ROLE" -p ORCLENTRA-system
quinsql connect ORCLENTRA-direct
```
Expect:
```
ORA-01017: invalid credential or not authorized
hint: CREATE SESSION must reach the end user through a DB role granted to the mapped data role (DDSLAB_USER_DB_ROLE → DDSLAB_SALESREP_ROLE)
```

**Step 8 — restore**

```bash
quinsql file examples/dds-lab/03_direct_user_logon.sql examples/dds-lab/lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql connect ORCLENTRA-direct
```
Expect: the step 1 banner again; `/quit`.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario B direct-app

**Needs:** `01 entra`, `02`, `04 entra` (application identity + logon role chain), `07`; profile `ORCLENTRA-agent`.

**Pre-check**
```bash
quinsql file examples/dds-lab/08_verify.sql -p ORCLENTRA-system
```
Expect: `Token logon form : option c`.

**Step 1 — connect (no browser)**

```bash
quinsql connect ORCLENTRA-agent
```
Expect:
```
connected to ORCLENTRA-agent (tcps://<db_host>:2484/ORCLENTRA) as <client_id> (DDSLAB_APP) in N ms
```
Prompt: `DDSLAB_APP@ORCLENTRA-agent ▸` — direct-app profiles name the session
account, not the OAuth client id; the client id stays visible in the
connect banner and in `/deepsec euc` → `identity.subject`.

**Step 2 — who am I**

```sql
SHOW USER
SELECT SYS_CONTEXT('USERENV','SESSION_USER') FROM dual;
SELECT role_name FROM v$end_user_data_role;
```
Expect:
```
USER is "DDSLAB_APP"

XS$NULL

ROLE_NAME
DDSLAB_APP_LOGON_ROLE
```
`SHOW USER` reports the identity that opened the connection — on an
`XS$NULL` session the database's `AUTHENTICATED_IDENTITY` (the application
identity here, the end user on a direct token logon). The attached end user
is shown by `/deepsec euc`, not by `SHOW USER`.

**Step 3 — disabled role is not active**

```sql
SELECT COUNT(*) FROM ddslab.products;
```
Expect:
```
COUNT(*)
       0
```
`DDSLAB_CATALOG_ROLE` (all six products) is DISABLED by default and nothing
requested it, so `PRODUCTS` is reachable only through the ENABLED
`DDSLAB_APP_LOGON_ROLE`. Its data grant `APP_PROD_BUDGET` allows rows with
`list_price <= LAB_CTX.max_amount`; no context attribute was pushed and
`max_amount` defaults to `0`, so no row qualifies. The result is `0`, not
`ORA-00942` — the data grant exists, it just matches nothing. Every ENABLED
data role granted to the application identity is activated for every end
user automatically, which is why only the logon role is ENABLED and its
data grant is gated by an attribute the application has to push (step 6).

**Step 4 — context document**

```sql
/deepsec euc
/quit
```
Expect: `profile.access = direct-app`, `session.end_user = "DDSLAB_APP"`,
`session.account = DDSLAB_APP`.

**Step 5 — `--dds` on direct-app pushes an application-only context**

```bash
echo '{"data_roles":["DDSLAB_CATALOG_ROLE"]}' > /tmp/roles.json
quinsql connect ORCLENTRA-agent --dds /tmp/roles.json
```
Expect: the connect pushes the role (`database_access_token` +
`data_roles` — the application-only form; `session.payload_form =
"application-only"` under `/deepsec euc`) and prints
`DDS context attached (1 roles, 0 attributes)`; the TUI then opens directly,
with no key press. After `/quit` the terminal shows:
```
DDS context attached (1 roles, 0 attributes)
Connected to ORCLENTRA-agent as <client_id> (DDSLAB_APP)
DDS context released: 1 context reset to defaults, 0 requested roles dropped
```
```sql
SELECT COUNT(*) FROM ddslab.products;
/deepsec unset data_roles-=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
```
Expect: `6` — the application identity's granted-but-disabled
`DDSLAB_CATALOG_ROLE` is activated by the application-only context (the
database authorizes the request against the identity's grants). After
`unset` the push carries no roles and `PRODUCTS` is reachable only through
the ENABLED `DDSLAB_APP_LOGON_ROLE`, whose `APP_PROD_BUDGET` grant is
limited to `list_price <= max_amount`; `max_amount` defaults to `0`, so the
count is `0` (not `ORA-00942`: the grant exists, no row qualifies).

`☐ pass  ☐ fail — note: ______________________`

**Step 6 — the application pushes its own attribute and gates rows**

Still on `ORCLENTRA-agent`:
```sql
/deepsec set attributes.DDSLAB.LAB_CTX.max_amount=20
SELECT product_id, name, list_price FROM ddslab.products ORDER BY list_price;
/deepsec set attributes.DDSLAB.LAB_CTX.max_amount=9000
SELECT COUNT(*) FROM ddslab.products;
/deepsec euc --raw
/deepsec eval
/deepsec unset attributes.DDSLAB.LAB_CTX.max_amount
SELECT COUNT(*) FROM ddslab.products;
/quit
```
Expect: after `max_amount=20` two rows (`201 Widget Standard 9.99`,
`203 Gadget Mini 14.75`); after `9000` the count is `6`; `--raw` shows
`database_access_token` + `attributes: [{name: "DDSLAB.LAB_CTX", values:
{max_amount: 9000}}]` and the footer `payload ≈ … bytes`; `eval` lists
`DDSLAB.APP_PROD_BUDGET` via `DDSLAB_APP_LOGON_ROLE` with
`← max_amount = 9000` and `DDSLAB.LAB_CTX_ATTR_ACCESS`; after `unset` the
count is `0` again. Attributes are readable by the application because
`06` grants `LAB_CTX_ATTR_ACCESS` to `DDSLAB_APP_LOGON_ROLE` (without it the
push is rejected with `ORA-01031` and rolled back). This is the
roles-vs-attributes contrast on one table: the requested data role opens
every row, the pushed attribute opens exactly the rows the application
asked for.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario C on-behalf-of with application identity

**Needs:** `01 entra`, `02`, `03 entra` (mary's data role), `04 entra` (application identity), `06` (context `LAB_CTX` for the attribute steps), `07`; `DDSLAB_APP_USER` must **not** exist (`05b … drop` if scenario E was run before); profile `ORCLENTRA-obo` (`obo_form` default = `single-token` — the pushed context carries only the OBO `database_access_token`; requires DB ≥ 23.26.4).

**Pre-check**
```bash
quinsql file examples/dds-lab/08_verify.sql -p ORCLENTRA-system
```
Expect: `Token logon form : option c`.

**Step 1 — connect**

```bash
quinsql connect ORCLENTRA-obo
```
Expect:
```
DDS context attached (0 roles, 0 attributes)
connected to ORCLENTRA-obo (tcps://<db_host>:2484/ORCLENTRA) as mary@<my_company>.onmicrosoft.com (DDSLAB_APP) in N ms
```
Prompt: `mary@ORCLENTRA-obo ▸`.

**Step 2 — who am I**

```sql
SHOW USER
SELECT SYS_CONTEXT('USERENV','SESSION_USER') su, SYS_CONTEXT('USERENV','AUTHENTICATION_METHOD') am FROM dual;
SELECT role_name FROM v$end_user_data_role ORDER BY 1;
SELECT COUNT(*) FROM ddslab.customers;
```
Expect:
```
USER is "DDSLAB_APP"

SU        AM
XS$NULL   TOKEN_GLOBAL

ROLE_NAME
DDSLAB_APP_LOGON_ROLE
DDSLAB_SALESREP_ROLE

3
```
`SHOW USER` is the application identity the connection was opened as; mary
is the attached end user (prompt, `/deepsec euc`), and her
`DDSLAB_SALESREP_ROLE` is what makes `customers` readable.

**Step 3 — context document**

```sql
/deepsec euc
```
Expect, under **status**:
- `session.end_user` = mary's object ID — the GUID in the `oid` claim of
  every token below, not her UPN. This value comes from the database: it is
  the end user it resolved from the pushed context, and for Entra tokens
  that is the `oid`.
- `session.account = DDSLAB_APP`, `session.attached = true`,
  `session.payload_form = "single-token"`,
  `session.end_user_token_audience = "application"`.
- `provenance = {}`; `data_roles` and `attributes` in the context document
  are empty. Nothing is requested in single-token form: the database reads
  mary's roles from the OBO token itself.

Under **end-user context**:
- `identity.name` = mary's UPN (`mary@<my_company>.onmicrosoft.com`);
  `identity.subject` = the `sub` of her sign-in token (`claims.access_token`).
- `claims.app_token` is the **OBO** token, which is what the database
  receives: `aud` = the database Application ID URI, `scp =
  sessions:scope:connect`, `roles = [DDS_WEST]`. Its `sub` is mary's
  *pairwise* subject: an opaque string, not a GUID, that Entra issues per
  user **and** per application. It therefore differs from the `sub` in
  `claims.access_token` (issued for the QuinSQL client), while `oid`, `upn`
  and `sid` are the same in both.
- `claims.logon_token` is the client-credentials token, the session logon
  credential. It has no user claims: its `sub` = `oid` = the QuinSQL
  client's service principal.

**Step 4 — set and unset an attribute**

```sql
/deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
/deepsec euc
SELECT COUNT(*) FROM ddslab.customers;
/deepsec unset attributes.DDSLAB.LAB_CTX.network_zone
/deepsec euc
SELECT COUNT(*) FROM ddslab.customers;
```
Expect: `pushed`; `euc` lists `attributes.DDSLAB.LAB_CTX.network_zone = CORP`
with provenance `user` (`dirty: false` — the `set` pushed immediately, so
there is no pending local edit); `5` (the 2 RESTRICTED WEST rows
are now visible); `pushed`; `euc` now lists `network_zone = ""` with
provenance `default` (the schema default, explicitly re-asserted — the
attribute is *not* gone); `3` (back to the empty default — an attribute
that is not pushed never widens).

Why `unset` pushes an empty value: the database keeps one end-user security
context per token (60 min of inactivity, `DBA_END_USER_SECURITY_CONTEXTS`)
and *merges* every push — a key left out keeps its previous value.
QuinSQL therefore always sends the complete document:
schema defaults overlaid with your edits, for every context ever pushed
under this token.

**Step 4b — typed attributes: integer and nested object**

`LAB_CTX` also declares `max_amount` (`integer`, default `0`) and `limits`
(`object` with `region: string ""` and `max: integer 0`) — the only
attribute types besides `string` that `CREATE END USER CONTEXT` accepts
(`number`, `boolean` and `array` are refused with `ORA-52652`). The value
after `=` is parsed as JSON, so numbers and objects are sent typed, not as
text.

```sql
SELECT COUNT(*) FROM ddslab.orders;
/deepsec set attributes.DDSLAB.LAB_CTX.max_amount=9000
SELECT COUNT(*) FROM ddslab.orders;
/deepsec set attributes.DDSLAB.LAB_CTX.limits={"region":"EAST","max":50000}
SELECT region, COUNT(*) FROM ddslab.customers GROUP BY region ORDER BY 1;
/deepsec set attributes.DDSLAB.LAB_CTX.limits.max=20000
SELECT region, COUNT(*) FROM ddslab.customers GROUP BY region ORDER BY 1;
/deepsec euc
/deepsec unset attributes.DDSLAB.LAB_CTX.limits
/deepsec unset attributes.DDSLAB.LAB_CTX.max_amount
SELECT COUNT(*) FROM ddslab.orders;
SELECT COUNT(*) FROM ddslab.customers;
```
Expect: `4` (WEST orders with `amount <= 5000`); `pushed`; `5` (the 8000
order joins — `SALESREP_ORD_LIMIT`: `amount <= …lab_ctx.max_amount`,
compared numerically); `pushed`; `EAST 2, WEST 3` (PUBLIC EAST customers
with `deal_value <= 50000`: 33500 and 12000 — `SALESREP_CUST_LIMITS`
addresses the nested attributes as `…lab_ctx.limits.region` /
`…lab_ctx.limits.max`); `pushed`; `EAST 1, WEST 3` (only 12000 remains —
the dot-path edit changed one key inside the object); `euc` shows
`max_amount = 9000` and `limits = {"max": 20000, "region": "EAST"}`
(numbers unquoted); `pushed` ×2; `4`; `3` (`unset` re-asserts the schema
defaults `0` and `{"region": "", "max": 0}` — a nested object resets as a
whole).

Negative — the type is enforced by the database:
```sql
/deepsec set attributes.DDSLAB.LAB_CTX.max_amount=high
```
Expect:
```
execution error: ORA-52659: Fail to set the END USER CONTEXT.
  hint: an attribute key is not declared in the END USER CONTEXT, or a value does not match its declared type (string | integer | object) — check DBA_END_USER_CONTEXT_DEFINITIONS JSON_SCHEMA — the database rejected the context — change rolled back, previous context restored
```
The database answers `ORA-52659` for a type violation exactly as for an
unknown key; QuinSQL rolls the edit back and the previous context stays
attached (`SELECT COUNT(*) FROM ddslab.orders` is still `4`).

**Step 5 — add an application-granted role**

```sql
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
/deepsec unset data_roles-=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
```
Expect: `pushed`; `6`; `pushed`; `0`. The role is gone again — `data_roles`
is a set: `+=` adds, `-=` removes by name. The second count is `0`, not
`ORA-00942`, because the application identity's ENABLED
`DDSLAB_APP_LOGON_ROLE` stays active for mary as well, and its data grant
`APP_PROD_BUDGET` covers `PRODUCTS` for `list_price <= LAB_CTX.max_amount`.
`max_amount` is at its default `0`, so no row qualifies.

**Step 6 — roles and attributes that must be refused**

```sql
/deepsec set data_roles+=DDSLAB_SALESMGR_ROLE
/deepsec set attributes.DDSLAB.LAB_CTX.colour=red
/deepsec unset data_roles-=DDSLAB_SALESREP_ROLE
/deepsec set claims.sub=peter
```
Expect, one per command:
```
data role DDSLAB_SALESMGR_ROLE is not granted to application identity DDSLAB_APP — requestable: DDSLAB_APP_LOGON_ROLE, DDSLAB_CATALOG_ROLE. IdP-mapped roles come from the token claims only.  (client-side lint; the database would answer ORA-52600 on the next statement)
attribute "colour" is not defined in END USER CONTEXT DDSLAB.LAB_CTX — valid: clearance, department, limits, max_amount, network_zone  (client-side lint; the database would answer ORA-52659)
data role DDSLAB_SALESREP_ROLE comes from the token claims (AZURE_ROLE=DDS_WEST) and cannot be removed here — it is active for as long as the token carries that claim
refused: signed token claims are read-only
```
Note: a push is validated with an immediate round trip; if the database
rejects it, QuinSQL rolls the change back and restores the previous
context — the session never stays in the `Missing midtier token` state.

**Step 7 — reset**

```sql
/deepsec reset
SELECT COUNT(*) FROM ddslab.customers;
```
Expect: back to the login baseline and re-pushed, `dirty` cleared; `3`.

**Step 8 — raw view and history**

```sql
/deepsec euc --raw
/deepsec euc --raw --token
```
Expect: highlighted wire JSON with tokens redacted, then unredacted. The
single-token form sends **no** `end_user_token` — the document is `{ver,
database_access_token}` plus `data_roles`/`attributes` only (~1.8 KB live;
the database derives identity and roles from the OBO token). After
step 7 (`reset`) no attribute was set by you, so the document has **no**
`attributes` field — like an application that sets none — and a dim note
`QuinSQL also sends 3 schema defaults for its unset/reset handling (not
part of the application document)` records what QuinSQL adds for the
server merge. Press ↑: the `--token` command is **not** in the history.

**Step 9 — detach**

```sql
/deepsec clear
SELECT SYS_CONTEXT('USERENV','SESSION_USER') FROM dual;
SELECT role_name FROM v$end_user_data_role;
SELECT COUNT(*) FROM ddslab.customers;
SHOW USER
```
Expect: the clear reports
`mary end-user security context is no longer attached; session continues as application identity DDSLAB_APP (/deepsec reset re-attaches)`
(plus `server-side attributes reset to defaults` when attributes were
asserted), and the prompt switches to `DDSLAB_APP@ORCLENTRA-obo` until
`/deepsec reset` (or the next set push) re-attaches; then `XS$NULL`;
`DDSLAB_APP_LOGON_ROLE` only (mary's `DDSLAB_SALESREP_ROLE` left with
her context); `ORA-00942`; `USER is "DDSLAB_APP"` (unchanged — `SHOW USER`
is the connection identity before and after the clear; only the prompt
flips).

**Step 10 — re-attach**

```sql
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
```
Expect: context re-attached with mary + the role; `6`.

**Step 11 — reconnect keeps the edits**

```sql
/connect ORCLENTRA-obo
/deepsec euc
/quit
```
Expect: silent re-login (cached token); `DDSLAB_CATALOG_ROLE` still listed with
provenance `user` and re-pushed.

**Step 12 — bad context file**

```bash
echo '{"data_roles": 1}' > /tmp/bad.json
quinsql connect ORCLENTRA-obo --dds /tmp/bad.json
```
Expect: rejected *before* the IdP login (`data_roles must be an array of strings`).

**Step 13 — policy gate**

```bash
quinsql connect ORCLENTRA-obo
```
```sql
/profile policy ORCLENTRA-obo session=confirm
/quit
```
```bash
quinsql connect ORCLENTRA-obo
```
```sql
/deepsec set attributes.DDSLAB.LAB_CTX.clearance=L2
```
Expect:
- **`/profile policy`** reports
  `profile 'ORCLENTRA-obo' policy updated → …` and
  `reconnect (/connect) for the new policy to take effect` (a `/connect` is
  not enough — see the next point). The field is `session` (the session-control class, which DDS context
  changes belong to). The presets `confirm-writes` and `open` leave it at
  `allow`; only `plan-approval` sets it to `confirm`.
- **Restart:** profiles are read when `quinsql` starts, so the new policy
  applies only after `/quit` and a new `quinsql connect` (the cached sign-in
  is reused). `/connect` inside the session keeps the old policy, and the
  `set` is pushed straight away.
- **`/deepsec set`** shows
  `⚠  blast radius: SESSION  (/deepsec set attributes.DDSLAB.LAB_CTX.clearance=L2)`
  and `proceed? [Y/n]`. Answer `n`; expect
  `✘ execution cancelled — context not pushed; use /deepsec reset to discard`.
- **Nothing reached the database, but the edit is kept locally.** Run
  `/deepsec euc`:
  - the document still shows `clearance: "L2"` with provenance `user`;
  - `status.dirty = true` and `pushed.dirty = true`;
  - `pushed.at` and `pushed.payload_bytes` are unchanged from the last real
    push.

  So the edit is applied locally but not pushed: you can retry it (answer
  `y`) or discard it. `/audit` shows a Denied row for the refused command.

Restore:
```sql
/deepsec reset
/profile policy ORCLENTRA-obo global
/quit
```
The `reset` is a context change as well, so it prompts `[Y/n]` under this
policy. Answer `y`: the local edit is discarded, the login baseline is
re-pushed and `dirty` is cleared. After the `/quit`, the next
`quinsql connect` uses the global policy again.

**Step 14 — negative: push privilege removed**

```bash
quinsql exec "REVOKE CREATE END USER SECURITY CONTEXT FROM DDSLAB_APP_DB_ROLE" -p ORCLENTRA-system
quinsql connect ORCLENTRA-obo
```
Expect: the connect reports
```
DDS context rejected (ORA-52605: …) — connected as DDSLAB_APP without an end-user security context (/deepsec reset re-attaches once fixed)
```
followed by `Press any key to continue...`; the prompt reads
`DDSLAB_APP@ORCLENTRA-obo` and `SELECT COUNT(*) FROM ddslab.customers;` →
`ORA-00942` (no end user attached). `/quit`.

**Step 15 — restore**

```bash
quinsql file examples/dds-lab/04_application_identity.sql examples/dds-lab/lab_env.dbsrv26.sql entra -p ORCLENTRA-system
quinsql connect ORCLENTRA-obo
```
Expect: `04` ends with `re-created DATA GRANT DDSLAB.CATALOG_PROD_ACCESS …`
(it drops `DDSLAB_CATALOG_ROLE` and with it that grant — scenario D needs
it); then the step 1 banner again; `/quit`.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario C2 on-behalf-of two-token

**Needs:** same as scenario C; profile `ORCLENTRA-obo2` (`access =
"on-behalf-of"` + `obo_form = "two-token"`); the `DDS_WEST`/`DDS_ALL` app
roles defined on the **QuinSQL client** registration (`ENTRAWEB_App`)
with mary / peter assigned — the `end_user_token` reads its `roles` from
there. (Before that assignment exists, two-token activates only
`DDSLAB_APP_LOGON_ROLE`: the OBO token authenticates but role resolution
moves to the `end_user_token`, which carries no `roles` for the client.)

**Step 1 — connect**

```bash
quinsql connect ORCLENTRA-obo2
```
Expect: the step-1 banner again (`DDS context attached …` + `connected to
ORCLENTRA-obo2 … as mary@… (DDSLAB_APP)`).

**Step 2 — wire form**

```sql
/deepsec euc --raw
```
Expect: `{ver, database_access_token, end_user_token}` — three fields
(two tokens; ~3.6 KB live), versus the single-token form's two. `euc`
shows `session.payload_form = "two-token"`.

**Step 3 — roles**

```sql
SELECT role_name FROM v$end_user_data_role ORDER BY 1;
SELECT COUNT(*) FROM ddslab.customers;
```
Expect: `DDSLAB_APP_LOGON_ROLE` + `DDSLAB_SALESREP_ROLE` (roles resolved
from the `end_user_token`'s `roles` claim — the client registration's app
roles); `3` — identical effective access to scenario C.

`/quit`.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario D on-behalf-of with password pool user

**Needs:** `01 entra`, `02`, `03 entra`, `05` (pool user `DDSLAB_POOL`, password `DdsLab#2026`), `06`, `07`; profile `ORCLENTRA-obo-pool` (saved in Entra scenario 0 with that password).

**Pre-check**
```bash
quinsql file examples/dds-lab/08_verify.sql -p ORCLENTRA-system
```
Expect: `Lab objects : complete, built for ENTRA`.

**Step 1 — connect with device code**

```bash
quinsql connect ORCLENTRA-obo-pool --no-browser
```
Expect, before the TUI opens:
```
To sign in, open https://login.microsoft.com/device on any device and enter code  XXXXXXXXX  (valid for 15:00)

Waiting for sign-in… (Ctrl-C to cancel)
Exchanging sign-in for a database token (on behalf of mary@<my_company>.onmicrosoft.com)…
DDS context attached (0 roles, 0 attributes)
```
Open the URL, enter the code and sign in as mary. If the browser still has
her Entra session ("Stay signed in?" answered Yes), Entra skips the
credential pages and shows only the approval page. Click **Approve**. The
TUI then opens connected as mary, with the banner line
`connected to ORCLENTRA-obo-pool (tcps://<db_host>:2484/ORCLENTRA) as mary@<my_company>.onmicrosoft.com (DDSLAB_POOL) in N ms`.
After `/quit` the terminal also shows
`Connected to ORCLENTRA-obo-pool as mary@<my_company>.onmicrosoft.com (DDSLAB_POOL)`
and `DDS context released: …`.

When a cached device-code sign-in from an earlier run has expired, the
output starts with `Refreshing sign-in…` and
`token refresh failed (… AADSTS700025: Client is public so neither 'client_assertion' nor 'client_secret' should be presented. …) — signing in again`
before the device code. Entra refuses the silent renewal and QuinSQL falls
back to a new device-code sign-in. The step still passes once the connect
completes.

When the cached sign-in is still valid, there is no device code and no
browser, with or without `--no-browser`. The output starts with
`Using cached sign-in for mary@<my_company>.onmicrosoft.com, expires in Ns`,
and there is no `Exchanging…` line because the on-behalf-of token is cached
too. To force the device-code sign-in, add `--fresh`.

**Step 2 — who am I**

```sql
SELECT SYS_CONTEXT('USERENV','SESSION_USER') su, SYS_CONTEXT('USERENV','AUTHENTICATION_METHOD') am FROM dual;
SELECT role_name FROM v$end_user_data_role;
SELECT COUNT(*) FROM ddslab.customers;
```
Expect:
```
SU        AM
XS$NULL   PASSWORD

ROLE_NAME
DDSLAB_SALESREP_ROLE

3
```
(only mary's role — a pool user has no data roles of its own)

**Step 3 — attribute change**

```sql
/deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
SELECT COUNT(*) FROM ddslab.customers;
```
Expect: `pushed`; `5` (the 2 RESTRICTED rows unhidden).

**Step 4 — observation (record it)**

```sql
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
```
Expect: `pushed` then `6` — a pool user may request roles granted to the
application identity named in `database_access_token` (the pool account
only opens the session, the push still carries the application token, so
the role check is against `DDSLAB_APP`'s grants).

If `products` returns `ORA-00942` although `SELECT role_name FROM
v$end_user_data_role` lists `DDSLAB_CATALOG_ROLE` and `/deepsec eval` shows
the role active with no `DDSLAB.PRODUCTS` grant, the `CATALOG_PROD_ACCESS`
grant is missing (run `08`, then `07`); the open session sees the grant on
its next statement, no re-push needed.

**Step 5 — detach**

```sql
/deepsec clear
SELECT SYS_CONTEXT('USERENV','SESSION_USER') FROM dual;
SHOW USER
SELECT COUNT(*) FROM ddslab.customers;
/quit
```
Expect: the clear reports
`mary end-user security context is no longer attached; session continues as pool account DDSLAB_POOL (/deepsec reset re-attaches)`
(plus `server-side attributes reset to defaults` when attributes were
asserted), and the prompt switches to `DDSLAB_POOL@ORCLENTRA-obo-pool` until
reset; then `DDSLAB_POOL`; `USER is "DDSLAB_POOL"`; `ORA-00942`.

**Step 6 — negative: push privilege removed**

```bash
quinsql exec "REVOKE CREATE END USER SECURITY CONTEXT FROM DDSLAB_POOL" -p ORCLENTRA-system
quinsql connect ORCLENTRA-obo-pool
```
Expect: the connect reports
`DDS context rejected (ORA-52605: …) — connected as DDSLAB_POOL without an end-user security context (/deepsec reset re-attaches once fixed)`
followed by `Press any key to continue...`; the prompt reads
`DDSLAB_POOL@ORCLENTRA-obo-pool` and
`SELECT COUNT(*) FROM ddslab.customers;` → `ORA-00942` (no end user
attached). `/quit`.

**Step 7 — restore**

```bash
quinsql file examples/dds-lab/05_pool_account.sql -p ORCLENTRA-system
quinsql connect ORCLENTRA-obo-pool
```
Type `DdsLab#2026` at the restore's password prompt; the reconnect prints
`DDS context attached (0 roles, 0 attributes)` with **no** pause. `/quit`.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario E on-behalf-of with IAM pool user

**Needs:** everything scenario C needs, plus `05b … create` (step 1 below) and `05b … drop` at the end (step 5). Same profile as scenario C; only the database changes.

**Step 1 — create the global user**

```bash
quinsql file examples/dds-lab/05b_iam_pool_account.sql examples/dds-lab/lab_env.dbsrv26.sql create -p ORCLENTRA-system
quinsql file examples/dds-lab/08_verify.sql -p ORCLENTRA-system
```
Expect:
```
created GLOBAL USER DDSLAB_APP_USER (AZURE_CLIENT_ID=<client_id>)
granted CREATE SESSION, CREATE END USER SECURITY CONTEXT to DDSLAB_APP_USER
NOTE: DDSLAB_APP_USER now shadows app identity DDSLAB_APP - option b is active (see 08_verify.sql)
```
and `08`: `Token logon form : option b (global user DDSLAB_APP_USER present …)`.

**Step 2 — connect: the global schema wins**

```bash
quinsql connect ORCLENTRA-obo
```
Expect:
```
connected to ORCLENTRA-obo (tcps://<db_host>:2484/ORCLENTRA) as mary@<my_company>.onmicrosoft.com (DDSLAB_APP_USER) in N ms
```

**Step 3 — who am I**

```sql
SELECT role_name FROM v$end_user_data_role;
SELECT COUNT(*) FROM ddslab.customers;
```
Expect: `DDSLAB_SALESREP_ROLE` only (no `DDSLAB_APP_LOGON_ROLE` — this is not an
application-identity session); `3`.

**Step 4 — attribute change, detach, leave**

```sql
/deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
SELECT COUNT(*) FROM ddslab.customers;
/deepsec clear
SELECT SYS_CONTEXT('USERENV','SESSION_USER') FROM dual;
/quit
```
Expect: `5`; the clear reports
`mary end-user security context is no longer attached; session continues as pool account DDSLAB_APP_USER (/deepsec reset re-attaches)`
plus `server-side attributes reset to defaults`, and the prompt switches
to `DDSLAB_APP_USER@…` until reset; `DDSLAB_APP_USER`. The session must
be closed before step 5 (`ORA-01940` otherwise).

**Step 5 — drop it, option c is back**

```bash
quinsql file examples/dds-lab/05b_iam_pool_account.sql examples/dds-lab/lab_env.dbsrv26.sql drop -p ORCLENTRA-system
quinsql connect ORCLENTRA-obo
```
Expect: `dropped USER DDSLAB_APP_USER - option c is active again`; banner with
`(DDSLAB_APP)`. `/quit`.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario F in-app-context

**Needs:** `01 entra`, `02`, `03 entra`, `04 entra`, `07`; `DDSLAB_APP_USER` absent; profile `ORCLENTRA-inapp`; the `DDS_*` app roles on the **QuinSQL client** registration (same prerequisite as scenario C2 — the `end_user_token`'s `aud` is the client, so its `roles` come from there; `user_scope` is optional for this pattern — without it `aud` is the database and the roles come from the database registration instead). Only option c has an application identity whose roles can contribute, so this scenario runs with c.

**Pre-check**
```bash
quinsql file examples/dds-lab/08_verify.sql -p ORCLENTRA-system
```
Expect: `Token logon form : option c`.

**Step 1 — connect**

```bash
quinsql connect ORCLENTRA-inapp
```
Expect:
```
connected to ORCLENTRA-inapp (tcps://<db_host>:2484/ORCLENTRA) as mary@<my_company>.onmicrosoft.com (DDSLAB_APP) in N ms
```

**Step 2 — context shows both sides**

```sql
/deepsec euc
SELECT role_name FROM v$end_user_data_role;
```
Expect from `/deepsec euc`:
- `profile.access = in-app-context`;
- `data_roles = []`, `attributes = {}` and `provenance = {}`: the document
  holds only what QuinSQL *requests*, and nothing is requested here;
- `status.session.payload_form = "two-token"`,
  `end_user_token_audience = "application"`, `account = DDSLAB_APP`;
- `session.end_user` = mary's UPN (`mary@<my_company>.onmicrosoft.com`),
  which the database resolves from the `end_user_token`;
- `claims.access_token` is mary's sign-in token, sent as `end_user_token`
  (`aud` = the QuinSQL client, `roles = [DDS_WEST]`);
- `claims.app_token` is the application's client-credentials token, sent as
  `database_access_token` and also the session logon (`aud` = the database;
  `sub` = `oid` = the QuinSQL client's service principal; no user claims).

The two sides appear in the active roles, which the database derives
itself: the `v$end_user_data_role` query lists `DDSLAB_APP_LOGON_ROLE` (the
application identity's ENABLED role) and `DDSLAB_SALESREP_ROLE` (mapped from
mary's `DDS_WEST` app role in the `end_user_token`).

**Step 3 — application-granted role**

```sql
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
/deepsec eval
/quit
```
Expect: `6` — authorized because the role is granted to the application, not to
mary; `eval` labels `DDSLAB_APP_LOGON_ROLE` and `DDSLAB_CATALOG_ROLE` as
`app-granted` and `DDSLAB_SALESREP_ROLE` as `user-mapped`.

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario G headless

**Needs:** same as scenario C; profile `ORCLENTRA-obo`.

**Step 1 — exec**

```bash
quinsql exec "SELECT COUNT(*) FROM ddslab.customers" -p ORCLENTRA-obo; echo "exit=$?"
```
Expect exactly what a local profile prints — no sign-in / DDS lines:
```
COUNT(*)
────────
       3

1 row selected (N ms)
exit=0
```
With `-v` (`--verbose`) the progress goes to stderr first:
`Using cached sign-in for mary@…, expires in Ns` (or `Refreshing sign-in…`)
and `DDS context attached (0 roles, 0 attributes)`. Warnings and the
sign-in URL / device code print regardless of `-v`.

**Step 2 — file**

```bash
printf 'SHOW USER\nSELECT COUNT(*) FROM ddslab.customers;\n' > /tmp/s.sql
quinsql file /tmp/s.sql -p ORCLENTRA-obo
```
Expect (no sign-in / DDS lines without `-v`):
```
USER is "DDSLAB_APP"
COUNT(*)
────────
       3

1 row selected (N ms)
```

`☐ pass  ☐ fail — note: ______________________`

### Entra scenario H TLS trust

**Step 1** — scenario A step 1 already proved the wallet path connects.

**Step 2** — scenario 0 step 1 already proved "no wallet" fails with
`CN=<db_host>, issuer self-signed`.

**Step 3 — a self-signed leaf in the OS store is not a trust anchor**

```bash
sudo cp ~/.quinsql/wallets/<db_host>/ewallet.pem /etc/pki/ca-trust/source/anchors/<db_host>.pem
sudo update-ca-trust
quinsql connect-save --name tmp-ostrust --type entra --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLENTRA --config config/entra-id.toml
sudo rm /etc/pki/ca-trust/source/anchors/<db_host>.pem && sudo update-ca-trust
```
Expect: still `TLS <db_host>:2484… failed … not trusted` (expected — p11-kit
does not treat a non-CA certificate as an anchor).

**Step 4** — *needs a CA-signed server certificate on <db_host>*: with the private
CA in the OS store and no `--wallet-path`, the same `connect-save` must print
`TLS <db_host>:2484… ok`.

`☐ pass  ☐ fail — note: ______________________`
