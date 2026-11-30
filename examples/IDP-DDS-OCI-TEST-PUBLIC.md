# QuinSQL — OCI IAM + Deep Data Security: Manual Test Guide

**Scope:** manual, end-to-end tests of the QUINSQL-IDP-DDS feature with **OCI
IAM** against a lab database. This file is the *tester's* view: what must
exist before a test, the exact commands, and the exact expected result.

The lab is **self-contained**: everything the tests need in the database is
created by the scripts under `examples/dds-lab/` ([Lab scripts](#lab-scripts)). No other lab, schema or
script is required or referenced. Everything runs through `quinsql`.

This guide covers the **OCI-bound PDB only** — one PDB per identity provider
is the lab layout.

**Environment** (This lab assumes that you have access to an Oracle AI Database 26ai (23.26.4) and an OCI IAM domain)

| Item | Value |
|---|---|
| Database | Oracle AI Database 23.26.4.0.0 (26ai), PDB `ORCLOCI`, host `<db_host>` |
| TCPS listener | `tcps://<db_host>:2484/ORCLOCI` (IAM logon only works with TCPS) |
| Plain listener | `<db_host>:1521/ORCLOCI` (metadata profile only) |
| DBA access | local profile `ORCLOCI-system` (`SYSTEM` on `<db_host>:1521/ORCLOCI`) — every lab script runs with `quinsql file <script> -p ORCLOCI-system`; `SYS` only for the one-time OCI `DBMS_CREDENTIAL` object |
| Server certificate | self-signed leaf `CN=<db_host>` → clients need `--wallet-path ~/.quinsql/wallets/<db_host>` containing `ewallet.pem` ([Client machine](#client-machine)) |
| Lab schema | `DDSLAB` — created by the scripts, owns the test tables, policies and the end-user context |
| OCI IAM | domain `https://idcs-<domain-id>.identity.oraclecloud.com`, client `<client_id>`, end user `mary`, groups `DDS_WEST` (mary), `DDS_ALL` |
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
- [OCI IAM scenarios](#oci-iam-scenarios)
  - [Step 0 database setup](#oci-step-0-database-setup)
  - [Scenario 0 profile creation and validation](#oci-scenario-0-profile-creation-and-validation)
  - [Scenario 1 testing connect profile](#oci-scenario-1-testing-connect-profile)
  - [Scenario A direct-user](#oci-scenario-a-direct-user)
  - [Scenario B direct-app](#oci-scenario-b-direct-app)
  - [Scenario C in-app-context with application identity](#oci-scenario-c-in-app-context-with-application-identity)
  - [Scenario D in-app-context with password pool user](#oci-scenario-d-in-app-context-with-password-pool-user)
  - [Scenario F in-app-context](#oci-scenario-f-in-app-context)
  - [Scenario G headless](#oci-scenario-g-headless)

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
| Applications / AI agents connect directly | `"direct-app"` | the **app's** client-credentials token | the application identity itself — there is no end user | `euc`, `eval` |
| Application accesses the DB **on behalf of** end users | `"on-behalf-of"` | **not implemented for OCI IAM yet** — OCI IAM mints OBO tokens (RFC 8693 token exchange, GA, Identity Propagation Trust) but DBRU 23.26.4 does not accept them; `connect-save --type oci` rejects it | — | — |
| End users operate **in the context of** an application | `"in-app-context"` | app token (→ `APPLICATION IDENTITY`) **or** pool account when `pool_user` is set | `database_access_token` = client-credentials (`sub` = application); the end user's roles come from the `end_user_token` | full (`set/unset/reset/clear`) |

The application identity's **enabled**
roles are active in every mediated pattern and its granted roles are
requestable — "data access based entirely on end-user authorization" is a
configuration consequence, not a database enforcement (the application
identity is resolved from the token's `appid`). On OCI the mediated
patterns are exercised as `in-app-context`.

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

The guide gives three ways to establish that connection. Options a and c are
covered in this lab; **option b is supported only for Microsoft Entra ID** and
has no scenario in this guide.

**Option a — password-authenticated connection pool user** (`05_pool_account.sql`, scenario D)

```sql
CREATE USER ddslab_pool IDENTIFIED BY <password>;
GRANT CREATE SESSION TO ddslab_pool;
GRANT CREATE END USER SECURITY CONTEXT TO ddslab_pool;
```
Session opened with username/password; `SESSION_USER = DDSLAB_POOL` until the
end-user context is attached. Works for both IdPs.

**Option b — IAM-authenticated connection pool user** (`05b_iam_pool_account.sql`, Entra only)

```sql
CREATE USER ddslab_app_user IDENTIFIED GLOBALLY AS 'AZURE_CLIENT_ID=<client id>';
GRANT CREATE SESSION TO ddslab_app_user;
GRANT CREATE END USER SECURITY CONTEXT TO ddslab_app_user;
```
Session opened with the app's client-credentials token; the token's client ID
resolves to this **global schema**, so `SESSION_USER = DDSLAB_APP_USER`. The
doc states this form is *supported only for Microsoft Entra ID* — it is listed
here for completeness and is not exercised by this guide.

**Option c — application identity-based connection** (`04_application_identity.sql`, scenarios B, C, F)

```sql
CREATE APPLICATION IDENTITY ddslab_app MAPPED TO 'IAM_OAUTH_CLIENT_ID=<client id>';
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
client ID and the database checks the global schema (b) *first* — on an
Entra-bound PDB, while `DDSLAB_APP_USER` exists every token logon lands in
it and option c is never reached; `08_verify.sql` always prints which form
is active (`Token logon form`). This guide's PDB is OCI-bound, so option c
is the only token logon form here.

### Lab scripts

All scripts run as `SYSTEM` with `quinsql file <script> [args] -p ORCLOCI-system`,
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
| `07_policies.sql` | 9 data grants (10 policies with `06`'s attribute grant): SALESREP = WEST `PUBLIC` rows, `DEAL_VALUE` masked; SALESMGR = all rows; `PRODUCTS` via `DDSLAB_CATALOG_ROLE` (all rows) and via `DDSLAB_APP_LOGON_ROLE` limited to `list_price <= max_amount` (`APP_PROD_BUDGET` — the direct-app demo: the application pushes its own budget attribute, default `0` → no rows; scenario B step 5). The SALESREP grants widen with attributes: `network_zone='CORP'` adds the RESTRICTED rows, `department='FINANCE'` unmasks `DEAL_VALUE`, `clearance='L2'` adds orders above 5000, `max_amount` (integer) adds WEST orders up to that amount, `limits.region`/`limits.max` (nested object) adds that region's PUBLIC customers up to that deal value (scenario C step 3b) | none |
| `09_directory_end_user.sql` | **optional, AD/LDAP scenarios only**: `END USER ASMITH` (no password); local `DDSLAB_AD_EMPLOYEE_ROLE` granted **to the END USER** (active without a request, not held by `DDSLAB_APP`) with `AD_EMP_PROD_ACCESS` (all of `products`); local DISABLED `DDSLAB_AD_WEST_ROLE` granted to `DDSLAB_APP` with 3 `AD_WEST_*` grants (customers WEST / `DEAL_VALUE` on `department='FINANCE'` / `LAB_CTX` attribute access). Only local roles can be granted to an END USER — an IdP-mapped role (`03`'s `MAPPED TO`) is refused with `ORA-52512`. `08` reports it on its own line; re-runnable (roles dropped + re-created with their grants) | none |
| `99_teardown.sql` | drops everything 02–07 and 09 created; IdP parameters untouched | none |

Rerun safety: `03`, `05`, `06` and `07` can be rerun on their own at any time
(`OR REPLACE`, or plain users). `02` and `04` are the destructive reruns —
`02` must be followed by `07`; `04` repairs its own damage. If `08` prints
`policies missing (…, absent: <names>) -> run 07_policies.sql`, that is the
whole fix; the full `99` + `02..07` rebuild is only for a partial lab.

**One PDB per IdP.** This lab binds `ORCLOCI` to OCI IAM permanently.
Nothing ever switches the binding on this PDB; always run `01` with the
`oci` argument here.

**Build the lab (first time)** — from `examples/dds-lab`:

```bash
quinsql file 08_verify.sql -p ORCLOCI-system                              # read "Next step"
quinsql file 00_remove_other_labs.sql -p ORCLOCI-system                   # only if 08 says "Other labs: ... present"
quinsql file 01_idp_switch.sql lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql file 02_schema.sql -p ORCLOCI-system
quinsql file 03_direct_user_logon.sql lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql file 04_application_identity.sql lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql file 05_pool_account.sql -p ORCLOCI-system                        # type DdsLab#2026
quinsql file 06_end_user_context.sql -p ORCLOCI-system
quinsql file 07_policies.sql -p ORCLOCI-system
quinsql file 08_verify.sql -p ORCLOCI-system
```

Expected last `08` output:

```
Identity provider  : OCI  (IDENTITY_PROVIDER_TYPE = OCI_IAM)
Lab schema + data  : present  (DDSLAB: 12 customers, 20 orders, 6 products)
Lab objects        : complete, built for OCI  (4 data roles, app identity, pool user, context, 10 policies)
Token logon form   : option c  (application identity DDSLAB_APP; DDSLAB_APP_USER absent)
Other labs         : none
Next step          : ready for OCI tests.
```

Whatever `08` prints under `Next step` is the only thing to do; if it says
`partial`, run `99` and rebuild from `02`.

### Client machine

| Item | How |
|---|---|
| Server certificate for TCPS | `mkdir -p ~/.quinsql/wallets/<db_host> && openssl s_client -connect <db_host>:2484 -showcerts </dev/null 2>/dev/null \| openssl x509 -outform PEM > ~/.quinsql/wallets/<db_host>/ewallet.pem` |
| Metadata profile | `quinsql connect-save --name ORCLOCI-system --dsn <db_host>:1521/ORCLOCI --user system` (password stored). Every external profile names it (`metadata_profile = "ORCLOCI-system"`). |
| Browser (auth-code) | any; the loopback callback is `http://<client_host>:5000/callback` |
| IdP config file | `config/oci-iam.toml`, copied from `examples/idp-config/`, with `client_secret` filled in and `user_scope = "https://<client_host>/quinsql/access"` under `[idp]` (optional for `in-app-context` — with it the end user signs in to the client app; without it the `end_user_token` carries the database audience and `connect-save` warns). The `[database] access` line is changed per profile ([Profiles used by the scenarios](#profiles-used-by-the-scenarios)). |

### Identity provider registrations

| IdP | Required settings |
|---|---|
| OCI confidential app (OCIWEB_App) | redirect URI `http://<client_host>:5000/callback`; grants: Authorization Code, Client Credentials, Refresh Token, JWT Assertion — device code **not enabled**; **resource server** on the client app: primary audience `https://<client_host>/quinsql/` + scope `access` (→ `user_scope`), authorised for the client under *Authorized resources* alongside the DB scope; resource app needs *Allow token refresh* for `offline_access` sign-in renewal; resource scope `https://<db_host>:1521/ORCLOCIall`; custom claim `group`; groups `DDS_WEST` (mary), `DDS_ALL` (peter) |

### Profiles used by the scenarios

| Profile | Type / `--grant` | `[database]` line in the TOML | Scenario |
|---|---|---|---|
| `ORCLOCI-direct` | oci / `auth-code` | `access = "direct-user"` | OCI A |
| `ORCLOCI-agent` | oci / `client-credentials` | `access = "direct-app"` | OCI B |
| `ORCLOCI-inapp` | oci / `auth-code` | `access = "in-app-context"` | OCI C, F, G |
| `ORCLOCI-inapp-pool` | oci / `auth-code` | `access = "in-app-context"` + `pool_user = "ddslab_pool"` | OCI D |

The profiles are created in OCI scenario 0 (the `connect-save` validation
is itself under test there).

### Sign-in reuse and the connect flags

`quinsql connect <profile>` reuses the cached sign-in while it has at least
15 minutes left (`Using cached sign-in for mary, expires in Ns`), renews it
silently through the refresh token below that (`Refreshing sign-in…`), and
only opens the browser / prints a device code when neither is possible. For
a new login session with the identity
provider, both
`connect` and the REPL's `/connect` take the same three flags as
`connect-test`:

| Flag | Effect |
|---|---|
| `--fresh` | Ignore the cached tokens and the refresh token: a new interactive sign-in (browser or device code) and a new application token. If the browser still has an IdP session the sign-in may complete by SSO without a credential prompt |
| `--login` | `--fresh` plus `prompt=login`: the IdP shows its credential page even when SSO is alive. Use this to demo the login or to sign in as another user |
| `--no-browser` | Do not open a browser; print the URL (auth-code) or the device code instead. The auth-code grant still finishes on the registered callback `http://<client_host>:5000/callback` — the browser must reach port 5000 of the machine running `quinsql` under that host name (device code is not enabled on the OCI app, so there is no device-code fallback) |

```bash
quinsql connect ORCLOCI-inapp --login        # demo: full IdP login every time
```
```sql
/connect ORCLOCI-inapp --fresh               # inside the REPL: re-authenticate, keep /deepsec edits
```

The flags apply to that one sign-in only; a later `/connect` without flags
goes back to reusing the cache. On a local profile they are ignored with a
notice (`--login ignored: profile 'X' is a local profile`). `/deepsec reset`
and the push path still renew silently — the flags never change that.

---

## OCI IAM scenarios

Commands in `bash` blocks are typed in the shell; commands in `sql` blocks are
typed inside the QuinSQL TUI. Compare with the **Expect** block, then move on.
Every scenario starts with a **Needs** line (the lab scripts it depends on) and
a **Pre-check**; if `08_verify.sql` does not print what the pre-check expects,
go back to step 0 — do not start the scenario.

OCI specifics that matter here: the end user is `mary`
(not an e-mail address); the application client ID is
`<client_id>`; the IdP mapping keys are
`IAM_OAUTH_GROUP` / `IAM_OAUTH_CLIENT_ID`; the browser callback is
`http://<client_host>:5000/callback`; **device code is not enabled** on the OCI
app, so every end-user profile uses `auth-code`; **option b does not exist**
for OCI.

### OCI step 0 database setup

**Signing-key credential (SYS, once per PDB).** OCI token validation needs
the `SYS.OCI_IAM_DOMAIN_DB_CRED$` credential — username = the OCIDB_Resource
application's **client id** `<db_resource_client_id>`, password = its
client secret. It must be
created as `SYS AS SYSDBA` inside `ORCLOCI`: a credential created by `SYSTEM`
lands in the wrong schema (`01` reports `exists but is owned by SYSTEM, not
SYS`). One-time setup:

```bash
quinsql connect-save --name ORCLOCI-sys --user sys --sysdba --dsn //<db_host>:1521/orcloci
quinsql exec "BEGIN DBMS_CREDENTIAL.CREATE_CREDENTIAL(credential_name => 'OCI_IAM_DOMAIN_DB_CRED\$', username => '<db_resource_client_id>', password => '<OCIDB_Resource client secret>'); END;" -p ORCLOCI-sys
```

If the PDB was **cloned** from another lab PDB the credential already exists
(`ORA-27477: "SYS"."OCI_IAM_DOMAIN_DB_CRED$" already exists`) but still holds
the *other* resource application's client id — token validation then fails
against `OCIDB_Resource`. Update it in place instead (username and password
are separate attributes):

```bash
quinsql exec "BEGIN DBMS_CREDENTIAL.UPDATE_CREDENTIAL(credential_name => 'OCI_IAM_DOMAIN_DB_CRED\$', attribute => 'USERNAME', value => '<db_resource_client_id>'); DBMS_CREDENTIAL.UPDATE_CREDENTIAL(credential_name => 'OCI_IAM_DOMAIN_DB_CRED\$', attribute => 'PASSWORD', value => '<OCIDB_Resource client secret>'); END;" -p ORCLOCI-sys
quinsql exec "SELECT owner, username FROM dba_credentials WHERE credential_name = 'OCI_IAM_DOMAIN_DB_CRED\$'" -p ORCLOCI-system
```
Expect `SYS,<db_resource_client_id>`.

`01_idp_switch.sql … oci` checks this credential and prints
`credential SYS.OCI_IAM_DOMAIN_DB_CRED$ present (username = <db_resource_client_id>)`
when it is right — compare the username; if the credential is missing or
owned by another schema, `01` prints a NOTE and continues.

From the repository root:

```bash
cd examples/dds-lab
quinsql file 08_verify.sql -p ORCLOCI-system
```

Then follow the line that matches what `08` printed:

| `08` says | Do |
|---|---|
| `Next step : ready for OCI tests.` | nothing — go to OCI scenario 0 |
| `Other labs : … present` | `quinsql file 00_remove_other_labs.sql -p ORCLOCI-system` (type `DROP`), then re-run `08` and follow its new line |
| `Lab schema + data : missing` or `Lab objects : missing` (empty PDB) | the full build: |

```bash
quinsql file 01_idp_switch.sql lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql file 02_schema.sql -p ORCLOCI-system
quinsql file 03_direct_user_logon.sql lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql file 04_application_identity.sql lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql file 05_pool_account.sql -p ORCLOCI-system                 # type DdsLab#2026
quinsql file 06_end_user_context.sql -p ORCLOCI-system
quinsql file 07_policies.sql -p ORCLOCI-system
```

| `08` says | Do |
|---|---|
| `Lab objects : partial …` | `quinsql file 99_teardown.sql -p ORCLOCI-system`, then the full build above |

The full build creates the complete lab; the scenarios can then be run in any
order (the **Needs:** line of each scenario is for tracing failures, not a list
of scripts to run).

`01 … oci` needs the one-time `SYS` credential `OCI_IAM_DOMAIN_DB_CRED$`
described above; if it is missing `01` prints a NOTE with the
`DBMS_CREDENTIAL.CREATE_CREDENTIAL` template and continues — create it as
`SYS`, then re-run `01`.

In every case finish with:

```bash
quinsql file 08_verify.sql -p ORCLOCI-system
cd ../..
```
Expect:
```
Identity provider  : OCI  (IDENTITY_PROVIDER_TYPE = OCI_IAM)
Lab schema + data  : present  (DDSLAB: 12 customers, 20 orders, 6 products)
Lab objects        : complete, built for OCI  (4 data roles, app identity, pool user, context, 10 policies)
Token logon form   : option c  (application identity DDSLAB_APP; DDSLAB_APP_USER absent)
Other labs         : none
Next step          : ready for OCI tests.
```

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario 0 profile creation and validation

**Needs:** step 0 complete (`05_pool_account.sql` for the `ORCLOCI-inapp-pool` save).

**Step 1 — save without a wallet**

```bash
quinsql connect-save --name tmp-nowallet --type oci --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLOCI --config config/oci-iam.toml
```
Expect (exit code 1):
```
TLS <db_host>:2484… failed
connection failed: server certificate for <db_host>:2484 is not trusted (CN=<db_host>, issuer self-signed) — pass --wallet-path <dir> containing the server/CA certificate as ewallet.pem, or install the CA in the OS trust store
```

**Step 2 — wrong domain**

```bash
sed 's#^issuer *= *".*"#issuer = "https://idcs-00000000000000000000000000000000.identity.oraclecloud.com"#' config/oci-iam.toml > /tmp/idp.toml
quinsql connect-save --name tmp-idp --type oci --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config /tmp/idp.toml
```
Expect:
```
TLS <db_host>:2484… ok
Metadata profile ORCLOCI-system… ok (Oracle 23.26.4.0.0, DDS dictionary 7 views)
IdP oci… failed
identity provider discovery failed (https://idcs-00000000000000000000000000000000.identity.oraclecloud.com/.well-known/openid-configuration): …
```

**Step 3 — grant / access mismatch** (`config/oci-iam.toml` with `access = "in-app-context"`)

```bash
quinsql connect-save --name tmp --type oci --grant client-credentials \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config config/oci-iam.toml
```
Expect:
```
--grant client-credentials has no end user; it requires [database] access = "direct-app"
```

**Step 4 — on-behalf-of is rejected on OCI**

Set `[database] access = "on-behalf-of"` in `config/oci-iam.toml`, then:

```bash
quinsql connect-save --name tmp-obo --type oci --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config config/oci-iam.toml
```
Expect (exit code 1, nothing saved):
```
access = "on-behalf-of" is not supported with OCI IAM yet: the database does not accept OCI-issued on-behalf-of tokens (RFC 8693 token exchange) on this release and QuinSQL does not implement that exchange, so the database-access token could only be the application's own. Use access = "in-app-context", or an identity provider with an on-behalf-of grant (Entra ID)
```
OCI's delegation path is RFC 8693 token exchange behind an
Identity Propagation Trust; the OBO tokens it mints are
not accepted by DBRU 23.26.4 — planned for the next DBRU.

**Step 5 — create the four profiles.** Edit `config/oci-iam.toml` between
saves so `[database]` holds the line shown; press Enter at the wallet password
prompt. (`ORCLOCI-inapp` covers scenarios C/F/G — no OBO profile exists
for OCI.)

```bash
# access = "direct-user"
quinsql connect-save --name ORCLOCI-direct --type oci --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config config/oci-iam.toml

# access = "direct-app"
quinsql connect-save --name ORCLOCI-agent --type oci --grant client-credentials \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config config/oci-iam.toml

# access = "in-app-context"
quinsql connect-save --name ORCLOCI-inapp --type oci --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config config/oci-iam.toml

# access = "in-app-context"  +  pool_user = "ddslab_pool"
quinsql connect-save --name ORCLOCI-inapp-pool --type oci --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config config/oci-iam.toml
```
Expect for each (`Pool account` line only for `ORCLOCI-inapp-pool`, pool password `DdsLab#2026`):
```
Wallet password (set at download time, leave blank if none):
TLS <db_host>:2484… ok
Metadata profile ORCLOCI-system… ok (Oracle 23.26.4.0.0, DDS dictionary 7 views)
IdP oci… ok
Policy: global (inherits [policy] from config.toml)
Profile 'ORCLOCI-direct' saved to /home/oracle/.quinsql/profiles.db
Secrets were moved to the credential store — you can delete config/oci-iam.toml now.
```
**Step 6 — list**

```bash
quinsql connect-list
```
Expect: the four `ORCLOCI-*` profiles with `TYPE oci`, their grant and `Access:`.

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario 1 testing connect profile

**Needs:** profiles from OCI scenario 0. No database objects are used.

**Step 1 — first login**

```bash
quinsql connect-test ORCLOCI-inapp
```
Expect: URL printed, browser opens on the OCI sign-in page, sign in as mary.
Then: discovery via the `idcs-e156…` host, issuer `https://identity.oraclecloud.com/`,
ID-token signature verified against JWKS, access-token claims with
`sub = mary`, `group = [DDS_WEST]`, `client_id = <client_id>`.
No raw token strings.

**Step 2 — cached token**

```bash
quinsql connect-test ORCLOCI-inapp
```
Expect: `Using cached token (expires in Nm)`, no browser.

**Step 3 — fresh token**

```bash
quinsql connect-test ORCLOCI-inapp --fresh
```
Expect: new `iat`, no credential prompt while the IDCS session cookie is valid.

**Step 4 — application token**

```bash
quinsql connect-test ORCLOCI-inapp --app
```
Expect: an additional `Application token (database_access_token)` section with
`client_id = <client_id>` and the resource scope
`https://<db_host>:1521/ORCLOCIall` — for `in-app-context` the
client-credentials token is both the session logon and the
`database_access_token`; the sign-in token (audience = the client app's
`user_scope`) goes out as `end_user_token`.

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario A direct-user

**Needs:** `01 oci`, `02`, `03 oci`, `07`; profile `ORCLOCI-direct`. Pre-check: `08` → `ready for OCI tests`.

**Step 1 — connect**

```bash
quinsql connect ORCLOCI-direct
```
Expect:
```
connected to ORCLOCI-direct (tcps://<db_host>:2484/ORCLOCI) as mary in N ms
```
Prompt: `mary@ORCLOCI-direct ▸`; `dds` chip in the status bar.

**Step 2 — who am I**

```sql
SHOW USER
SELECT SYS_CONTEXT('USERENV','SESSION_USER') su, SYS_CONTEXT('USERENV','AUTHENTICATION_METHOD') am FROM dual;
SELECT role_name FROM v$end_user_data_role;
```
Expect:
```
USER is "mary"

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
Expect: `3`; three `WEST` `PUBLIC` rows, `DEAL_VALUE` empty.

**Step 4 — context document and refused manipulation**

```sql
/deepsec euc
/deepsec set data_roles+=DDSLAB_SALESMGR_ROLE
/quit
```
Expect: `identity.name = mary`, `profile.access = direct-user`, `session.account = null`,
`data_roles = []` — the first four keys sit in the first `euc` document
(end-user context), `session.*` in the second (status); then
```
refused: a direct end-user session cannot receive a replacement security context (ORA-46086) — use a profile with access = "on-behalf-of" or "in-app-context"
```

**Step 5 — negative: logon privilege removed, then restore**

```bash
quinsql exec "REVOKE DDSLAB_USER_DB_ROLE FROM DDSLAB_SALESREP_ROLE" -p ORCLOCI-system
quinsql connect ORCLOCI-direct
quinsql file examples/dds-lab/03_direct_user_logon.sql examples/dds-lab/lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql connect ORCLOCI-direct
```
Expect: `ORA-01017` with the *CREATE SESSION must reach the end user through a
DB role granted to the mapped data role* hint; after the restore the step 1
banner. `/quit`.

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario B direct-app

**Needs:** `01 oci`, `02`, `04 oci`, `07`; profile `ORCLOCI-agent`. Pre-check: `08` → `Token logon form : option c`.

**Step 1 — connect (no browser)**

```bash
quinsql connect ORCLOCI-agent
```
Expect:
```
connected to ORCLOCI-agent (tcps://<db_host>:2484/ORCLOCI) as <client_id> (DDSLAB_APP) in N ms
```
Prompt: `DDSLAB_APP@ORCLOCI-agent ▸` — direct-app profiles name the session
account, not the OAuth client id; the client id stays visible in the
connect banner and in `/deepsec euc` → `identity.subject`.

**Step 2 — who am I, disabled role, context**

```sql
SHOW USER
SELECT SYS_CONTEXT('USERENV','SESSION_USER') FROM dual;
SELECT role_name FROM v$end_user_data_role;
SELECT COUNT(*) FROM ddslab.products;
/deepsec euc
/quit
```
Expect:
```
USER is "DDSLAB_APP"

XS$NULL

ROLE_NAME
DDSLAB_APP_LOGON_ROLE

COUNT(*)
       0
```
`COUNT(*)` is `0`, not `ORA-00942`: `DDSLAB_CATALOG_ROLE` (all six products)
is DISABLED and nothing requested it, so `PRODUCTS` is reachable only
through the ENABLED `DDSLAB_APP_LOGON_ROLE`, whose data grant
`APP_PROD_BUDGET` allows `list_price <= LAB_CTX.max_amount`; no context
attribute was pushed and `max_amount` defaults to `0`, so no row qualifies.
Also `profile.access = direct-app`, `session.end_user = "DDSLAB_APP"`,
`session.account = DDSLAB_APP` (`SHOW USER` reports the identity that
opened the connection — on an `XS$NULL` session the database's
`AUTHENTICATED_IDENTITY`; the attached end user is shown by `/deepsec euc`).

**Step 3 — `--dds` on direct-app pushes an application-only context**

```bash
echo '{"data_roles":["DDSLAB_CATALOG_ROLE"]}' > /tmp/roles.json
quinsql connect ORCLOCI-agent --dds /tmp/roles.json
```
Expect: the connect pushes the role (`database_access_token` +
`data_roles` — the application-only form; `session.payload_form =
"application-only"` under `/deepsec euc`), followed by `Press any key to
continue...` before the TUI opens.
```sql
SELECT COUNT(*) FROM ddslab.products;
/deepsec unset data_roles-=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
```
Expect: `6` — the application identity's granted-but-disabled
`DDSLAB_CATALOG_ROLE` is activated by the application-only context. After
`unset` `PRODUCTS` is reachable only through the ENABLED
`DDSLAB_APP_LOGON_ROLE`, whose `APP_PROD_BUDGET` grant is limited to
`list_price <= max_amount`; `max_amount` defaults to `0`, so the count is
`0` (not `ORA-00942`: the grant exists, no row qualifies).

`☐ pass  ☐ fail — note: ______________________`

**Step 4 — the application pushes its own attribute and gates rows**

Still on `ORCLOCI-agent`:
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
{max_amount: 9000}}]`; `eval` lists `DDSLAB.APP_PROD_BUDGET` via
`DDSLAB_APP_LOGON_ROLE` with `← max_amount = 9000` and
`DDSLAB.LAB_CTX_ATTR_ACCESS`; after `unset` the count is `0` again.
Attributes are readable by the application because `06` grants
`LAB_CTX_ATTR_ACCESS` to `DDSLAB_APP_LOGON_ROLE` (without it the push is
rejected with `ORA-01031` and rolled back). Roles vs attributes on one
table: the requested data role opens every row, the pushed attribute opens
exactly the rows the application asked for.

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario C in-app-context with application identity

**Needs:** `01 oci`, `02`, `03 oci`, `04 oci`, `06`, `07`; profile `ORCLOCI-inapp` (`access = "in-app-context"` — the OCI on-behalf-of exchange is not implemented yet; the sign-in token's audience is the client app's `user_scope` — optional here — and travels as `end_user_token`). Pre-check: `08` → `Token logon form : option c`.

**Step 1 — connect**

```bash
quinsql connect ORCLOCI-inapp
```
Expect:
```
DDS context attached (0 roles, 0 attributes)
connected to ORCLOCI-inapp (tcps://<db_host>:2484/ORCLOCI) as mary (DDSLAB_APP) in N ms
```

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

**Step 3 — set and unset an attribute**

```sql
/deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
/deepsec euc
SELECT COUNT(*) FROM ddslab.customers;
/deepsec unset attributes.DDSLAB.LAB_CTX.network_zone
/deepsec euc
SELECT COUNT(*) FROM ddslab.customers;
```
Expect: `pushed`; `euc` lists `attributes.DDSLAB.LAB_CTX.network_zone = CORP`
with provenance `user` (`dirty: false` — the `set` pushed immediately); `5`;
`pushed`; `euc` now lists `network_zone = ""` with provenance `default`;
`3` again (empty default never widens — `unset` reasserts the schema
default because the server merges pushes.

**Step 3b — typed attributes: integer and nested object**

`max_amount` (`integer`) and `limits` (`object {region, max}`) are the two other attribute types
`CREATE END USER CONTEXT` accepts; the value after `=` is sent as typed
JSON.

```sql
SELECT COUNT(*) FROM ddslab.orders;
/deepsec set attributes.DDSLAB.LAB_CTX.max_amount=9000
SELECT COUNT(*) FROM ddslab.orders;
/deepsec set attributes.DDSLAB.LAB_CTX.limits={"region":"EAST","max":50000}
SELECT region, COUNT(*) FROM ddslab.customers GROUP BY region ORDER BY 1;
/deepsec set attributes.DDSLAB.LAB_CTX.limits.max=20000
SELECT region, COUNT(*) FROM ddslab.customers GROUP BY region ORDER BY 1;
/deepsec unset attributes.DDSLAB.LAB_CTX.limits
/deepsec unset attributes.DDSLAB.LAB_CTX.max_amount
SELECT COUNT(*) FROM ddslab.orders;
SELECT COUNT(*) FROM ddslab.customers;
/deepsec set attributes.DDSLAB.LAB_CTX.max_amount=high
```
Expect: `4`; `pushed`; `5`; `pushed`; `EAST 2, WEST 3`; `pushed`;
`EAST 1, WEST 3`; `pushed` ×2; `4`; `3`; last command rejected by the
database with `ORA-52659: Fail to set the END USER CONTEXT.` (the same
code as for an unknown key — type violation on the integer attribute),
edit rolled back, previous context restored.

**Step 4 — application-granted role**

```sql
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
/deepsec unset data_roles-=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
```
Expect: `pushed`; `6`; `pushed`; `ORA-00942` (the role is gone again —
`data_roles` is a set: `+=` adds, `-=` removes by name).

**Step 5 — refused changes**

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
data role DDSLAB_SALESREP_ROLE comes from the token claims (IAM_OAUTH_GROUP=DDS_WEST) and cannot be removed here — it is active for as long as the token carries that claim
refused: signed token claims are read-only
```
Note: a push is validated with an immediate round trip; if the database
rejects it, QuinSQL rolls the change back and restores the previous
context — the session never stays in the `Missing midtier token` state.

**Step 6 — reset, detach, re-attach, reconnect**

```sql
/deepsec reset
SELECT COUNT(*) FROM ddslab.customers;
/deepsec clear
SHOW USER
SELECT COUNT(*) FROM ddslab.customers;
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
/connect ORCLOCI-inapp
/deepsec euc
/quit
```
Expect: `3`; the clear reports
`mary end-user security context is no longer attached; session continues as application identity DDSLAB_APP (/deepsec reset re-attaches)`
(plus `server-side attributes reset to defaults` when attributes were
asserted), and the prompt switches to `DDSLAB_APP@ORCLOCI-inapp`; `USER is
"DDSLAB_APP"` (unchanged — `SHOW USER` is the connection identity before
and after the clear; only the prompt flips); `ORA-00942` (no data grant
reaches the bare application identity); the `set` pushes (1 role, 3
attributes incl. defaults) and re-attaches mary — the prompt returns to
`mary@ORCLOCI-inapp`; `6`; after `/connect` the `DDSLAB_CATALOG_ROLE` edit is
still listed with provenance `user`.

**Step 7 — negative: push privilege removed, then restore**

```bash
quinsql exec "REVOKE CREATE END USER SECURITY CONTEXT FROM DDSLAB_APP_DB_ROLE" -p ORCLOCI-system
quinsql connect ORCLOCI-inapp
```
Expect: the connect reports
`DDS context rejected (ORA-52605: …) — connected as DDSLAB_APP without an end-user security context (/deepsec reset re-attaches once fixed)`
followed by `Press any key to continue...`; the prompt reads
`DDSLAB_APP@ORCLOCI-inapp` and `SELECT COUNT(*) FROM ddslab.customers;` →
`ORA-00942` (no end user attached). `/quit`, then:
```bash
quinsql file examples/dds-lab/04_application_identity.sql examples/dds-lab/lab_env.dbsrv26.sql oci -p ORCLOCI-system
quinsql connect ORCLOCI-inapp
```
Expect: `04` ends with `re-created DATA GRANT DDSLAB.CATALOG_PROD_ACCESS …`
(it drops `DDSLAB_CATALOG_ROLE` and with it that grant — scenario D needs
it); then the step 1 banner. `/quit`.

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario D in-app-context with password pool user

**Needs:** `01 oci`, `02`, `03 oci`, `05` (`DDSLAB_POOL`, password `DdsLab#2026`), `06`, `07`; profile `ORCLOCI-inapp-pool` (saved in OCI scenario 0 with that password). Pre-check: `08` → `Lab objects : complete, built for OCI`.

**Step 1 — connect (auth-code; OCI has no device code)**

```bash
quinsql connect ORCLOCI-inapp-pool
```
Expect:
```
DDS context attached (0 roles, 0 attributes)
connected to ORCLOCI-inapp-pool (tcps://<db_host>:2484/ORCLOCI) as mary (DDSLAB_POOL) in N ms
```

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

**Step 3 — attribute change, observation, detach**

```sql
/deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
SELECT COUNT(*) FROM ddslab.customers;
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
/deepsec clear
SHOW USER
/quit
```
Expect: `5`; `pushed` then `6` — a pool user may request roles granted to
the application identity named in `database_access_token`; the clear reports
`mary end-user security context is no longer attached; session continues as pool account DDSLAB_POOL (/deepsec reset re-attaches)`
plus `server-side attributes reset to defaults`, and the prompt switches
to `DDSLAB_POOL@ORCLOCI-inapp-pool` until reset; `USER is "DDSLAB_POOL"`.

If `products` returns `ORA-00942` although `SELECT role_name FROM
v$end_user_data_role` lists `DDSLAB_CATALOG_ROLE` and `/deepsec eval` shows
the role active with no `DDSLAB.PRODUCTS` grant, the `CATALOG_PROD_ACCESS`
grant is missing (run `08`, then `07`); the open session sees the grant on
its next statement, no re-push needed.

**Step 4 — negative: push privilege removed, then restore**

```bash
quinsql exec "REVOKE CREATE END USER SECURITY CONTEXT FROM DDSLAB_POOL" -p ORCLOCI-system
quinsql connect ORCLOCI-inapp-pool
```
```sql
SELECT COUNT(*) FROM ddslab.customers;
/quit
```
Expect: the connect reports
`DDS context rejected (ORA-52605: …) — connected as DDSLAB_POOL without an end-user security context (/deepsec reset re-attaches once fixed)`
followed by `Press any key to continue...`; the prompt reads
`DDSLAB_POOL@ORCLOCI-inapp-pool`; `ORA-00942` (no end user attached). Then
restore:
```bash
quinsql file examples/dds-lab/05_pool_account.sql -p ORCLOCI-system
quinsql connect ORCLOCI-inapp-pool
```
The restore prompts for the password — type `DdsLab#2026`; the reconnect
prints `DDS context attached (0 roles, 0 attributes)` with **no** pause.

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario F in-app-context

**Needs:** `01 oci`, `02`, `03 oci`, `04 oci`, `07`; profile `ORCLOCI-inapp` (`user_scope` optional — without it the `end_user_token`'s audience is the database instead of the client app). Pre-check: `08` → `Token logon form : option c`.

**Step 1 — connect and inspect**

```bash
quinsql connect ORCLOCI-inapp
```
```sql
/deepsec euc
/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;
/deepsec eval
/quit
```
Expect: banner `… as mary (DDSLAB_APP)`; `profile.access = in-app-context` with
`DDSLAB_SALESREP_ROLE` (provenance `token`) and `DDSLAB_APP_LOGON_ROLE`
(provenance `application`); `6`; `eval` labels `app-granted` vs `user-mapped`.

`☐ pass  ☐ fail — note: ______________________`

### OCI scenario G headless

**Needs:** same as OCI scenario C; profile `ORCLOCI-inapp`.

```bash
quinsql exec "SELECT COUNT(*) FROM ddslab.customers" -p ORCLOCI-inapp; echo "exit=$?"
printf 'SHOW USER\nSELECT COUNT(*) FROM ddslab.customers;\n' > /tmp/s.sql
quinsql file /tmp/s.sql -p ORCLOCI-inapp
quinsql exec "SELECT COUNT(*) FROM ddslab.customers" -p ORCLOCI-inapp -v
```
Expect the first two to print exactly what a local profile would — `3`
(`1 row selected`), `exit=0`, then `USER is "DDSLAB_APP"` and `3` — with no
sign-in / DDS lines. The third (`-v`) adds on stderr
`Using cached sign-in for mary, expires in Ns` and
`DDS context attached (0 roles, 0 attributes)` before the result.

`☐ pass  ☐ fail — note: ______________________`
