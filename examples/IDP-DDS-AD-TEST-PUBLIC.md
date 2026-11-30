# QuinSQL — Active Directory + Deep Data Security: Manual Test Guide

**Scope:** manual, end-to-end tests of the QUINSQL-IDP-DDS feature with an
**Active Directory** directory login against the OCI-bound lab database. This file is
the *tester's* view: what must exist before a test, the exact commands, and
the exact expected result.

The lab is **self-contained**: everything the tests need in the database is
created by the scripts under `examples/dds-lab/`. No other lab, schema or
script is required or referenced. Everything runs through `quinsql`.

Directory profiles (`--type ad | ldap`) authenticate the person against the
directory and push the database-managed **END USER two-tuple**
`{ end_user_name, database_access_token }` on an application session (DDS
guide "Local Authentication for Application-Mediated Connections"). The
database never contacts the directory; it must know the END USER by name
(`09`) and the application (the `[idp]` client credentials) must be registered
in the IdP the PDB is bound to — the OCI-bound lab PDB is used here, nothing
is switched. Directory groups become `data_roles` and directory attributes
become `attributes` through the `[directory]` mapping; both show in `euc`
with provenance `directory`.

This guide runs on the **OCI-bound PDB** (`ORCLOCI`).

**Environment** (This lab assumes that you have access to an Oracle AI Database 26ai (23.26.4), Active Directory or LDAP server, and an OCI IAM domain)

| Item | Value |
|---|---|
| Database | Oracle AI Database 23.26.4.0.0 (26ai), PDB `ORCLOCI`, host `<db_host>` — bound to OCI IAM |
| TCPS listener | `tcps://<db_host>:2484/ORCLOCI` (token logon only works with TCPS) |
| Plain listener | `<db_host>:1521/ORCLOCI` (metadata profile only) |
| DBA access | local profile `ORCLOCI-system` (`SYSTEM` on `<db_host>:1521/ORCLOCI`) — every lab script runs with `quinsql file <script> -p ORCLOCI-system` |
| Server certificate | self-signed leaf `CN=<db_host>` → clients need `--wallet-path ~/.quinsql/wallets/<db_host>` containing `ewallet.pem` |
| Directory | `ldaps://ad2019.contoso.com:636`, CA `examples/certs/ad2019-cacert.pem`, user `asmith` / `Oracle123` |
| Lab schema | `DDSLAB` — created by the scripts, owns the test tables, policies, the end-user context and `END USER ASMITH` (`09`) |

Every scenario ends with a result box: `☐ pass  ☐ fail — note:`. Tick one and
note anything unexpected; that is the whole test record.

## Contents

- [Prerequisites](#prerequisites)
- [Active Directory scenarios](#active-directory-scenarios)
  - [Step 0 database setup](#ad-step-0-database-setup)
  - [Scenario 0 profile creation and validation](#ad-scenario-0-profile-creation-and-validation)
  - [Scenario I on-behalf-of with application identity](#ad-scenario-i-on-behalf-of-with-application-identity)
  - [Scenario J on-behalf-of with password pool user](#ad-scenario-j-on-behalf-of-with-password-pool-user)
  - [Scenario K headless](#ad-scenario-k-headless)

---

## Prerequisites

- **The DDS lab built on `ORCLOCI` for OCI IAM** with the scripts in
  `examples/dds-lab` (`01_idp_switch.sql … oci` through `07_policies.sql`),
  including the `SYS` credential `OCI_IAM_DOMAIN_DB_CRED$` and the IdP
  binding; `08_verify.sql` must print `complete, built for OCI`. The
  directory scenarios add `09_directory_end_user.sql` on top (step 0 below).
- **Client machine**: the TCPS wallet `~/.quinsql/wallets/<db_host>/ewallet.pem`
  and the metadata profile `ORCLOCI-system`
  (`quinsql connect-save --name ORCLOCI-system --dsn <db_host>:1521/ORCLOCI --user system`).
- Profiles used by the scenarios:

| Profile | Type / `--grant` | `[database]` / `[directory]` line in the TOML | Scenario |
|---|---|---|---|
| `ORCLOCI-ad-obo` | ad / — (`--user asmith`) | `access = "on-behalf-of"` + `[directory]` | AD I, K |
| `ORCLOCI-ad-obo-pool` | ad / — (`--user asmith`) | `access = "on-behalf-of"` + `pool_user = "ddslab_pool"` + `[directory]` | AD J |

- The `--fresh`/`--login`/`--no-browser` connect flags are **rejected** for
  `ad`/`ldap` profiles (`--fresh are only valid for oci/entra profiles`); a
  directory login binds on every connect anyway.

---

## Active Directory scenarios

### AD step 0 database setup

**Needs:** the DDS lab built for OCI IAM (`08` → `complete, built for OCI`).

```bash
cd examples/dds-lab
quinsql file 09_directory_end_user.sql -p ORCLOCI-system
quinsql file 08_verify.sql -p ORCLOCI-system
cd ../..
```
Expect `09` to print the END USER, `DDSLAB_AD_EMPLOYEE_ROLE` granted to it
with `AD_EMP_PROD_ACCESS`, the `DDSLAB_AD_WEST_ROLE` + its three grants, and
`08`:
```
Directory end user : present  (END USER ASMITH, DDSLAB_AD_WEST_ROLE + DDSLAB_AD_EMPLOYEE_ROLE, 4 AD_* policies)
```
(Only local roles can be granted to an END USER: `GRANT DATA ROLE
<IdP-mapped role> TO <end user>` fails with `ORA-52512` — IdP-mapped roles
are activated by token group claims only.)

`☐ pass  ☐ fail — note: ______________________`

### AD scenario 0 profile creation and validation

Fill `[idp]` of `examples/idp-config/ad-contoso.toml` with the OCI values of
`oci-iam.toml` (same confidential application), then:

**Step 1 — `--grant` is rejected for a directory type**

```bash
quinsql connect-save --name ORCLOCI-ad-obo --type ad --user asmith --grant auth-code \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config examples/idp-config/ad-contoso.toml
```
Expect: a validation error naming `--grant` (not valid for `ldap`/`ad`); nothing saved.

**Step 2 — wrong directory password: nothing is saved**

```bash
quinsql connect-save --name ORCLOCI-ad-obo --type ad --user asmith \
  --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> --config examples/idp-config/ad-contoso.toml
```
Type a wrong password at `Directory password for asmith:`. Expect the check
sequence `TLS … ok`, `Metadata profile ORCLOCI-system… ok`, then
`Ldaps://ad2019.contoso.com:636 as asmith… failed` with
`invalid directory credentials for asmith (bad password)`; `quinsql profile list`
does not show `ORCLOCI-ad-obo`.

**Step 3 — save**

Same command, password `Oracle123`. Expect:
```
Ldaps://ad2019.contoso.com:636 as asmith… ok
IdP oci… ok
```
then the profile saved. The directory password is in the credential store —
no later prompt.

**Step 4 — pool variant**

Uncomment `pool_user = "ddslab_pool"` in a copy of the TOML and save it as
`ORCLOCI-ad-obo-pool` (password prompts: directory `Oracle123`, pool `DdsLab#2026`).

**Step 5 — `connect-test`**

```bash
quinsql connect-test ORCLOCI-ad-obo
quinsql connect-test ORCLOCI-ad-obo --fresh
```
Expect: the first prints `Directory login: ldaps://… as asmith`, the directory
block as JSON — `dn`, `username = "asmith"`, `groups` with `source`
(`member-of` ×2, `primary` for `Domain Users`) and `role` (only
`DeepSec_WEST` → `DDSLAB_AD_WEST_ROLE`; the others map to `AD_EMPLOYEES` /
`DOMAIN_USERS` but `role_filter = "^DDSLAB_"` keeps them out of
`data_roles`), `attributes = { "DDSLAB.LAB_CTX": { "department": "FINANCE" } }`
— then the `Application token (database_access_token)` claims. The second
fails before anything runs:
`--fresh are only valid for oci/entra profiles ('ORCLOCI-ad-obo' is type ad)`.

`☐ pass  ☐ fail — note: ______________________`

### AD scenario I on-behalf-of with application identity

**Needs:** AD step 0; profile `ORCLOCI-ad-obo`.

**Step 1 — connect**

```bash
quinsql connect ORCLOCI-ad-obo
```
Expect (no browser, no prompt):
```
Directory bind ldaps://ad2019.contoso.com:636 as asmith…
DDS context attached (1 roles, 1 attributes incl. defaults)
Connected to ORCLOCI-ad-obo as asmith (directory, DDSLAB_APP)
```
`quinsql connect ORCLOCI-ad-obo --login` must instead fail with the
"only valid for oci/entra profiles" error.

**Step 2 — who am I, which roles**

```sql
SELECT SYS_CONTEXT('USERENV','SESSION_USER') FROM dual;
SELECT role_name FROM v$end_user_data_role ORDER BY 1;
/deepsec euc
```
Expect `XS$NULL`; roles `DDSLAB_AD_WEST_ROLE` (requested — the directory
group, honoured because `DDSLAB_APP` holds it), `DDSLAB_APP_LOGON_ROLE`
(enabled app role), `DDSLAB_AD_EMPLOYEE_ROLE` (granted to END USER `ASMITH`
by `09`, active without any request). `euc`: `identity.name = "asmith"` (END
USER two-tuple, no `claims.access_token`), `data_roles =
["DDSLAB_AD_WEST_ROLE"]`, `attributes.DDSLAB.LAB_CTX.department = "FINANCE"`,
a `directory` block with the DN, the three groups and their mapped roles,
`provenance` `directory` for both; `status.token_lifetimes` has only `app`.

**Step 3 — effective access from the directory attribute**

```sql
SELECT region, sensitivity, deal_value FROM ddslab.customers;
SELECT COUNT(*) FROM ddslab.products;
/deepsec eval
```
Expect: three `WEST` `PUBLIC` rows **with `DEAL_VALUE` filled** — the AD
`department = Finance` was pushed as `FINANCE` and `AD_WEST_CUST_FINANCE`
matches; `products` → `6` through the END-USER-granted
`DDSLAB_AD_EMPLOYEE_ROLE`, nothing requested. `eval` lists the three roles
with reasons `directory group DeepSec_WEST · requested`, `app-granted
DDSLAB_APP · enabled by default`, `granted to END USER ASMITH`, and the
`CUSTOMERS` grants annotated `← department = 'FINANCE'`.

**Step 4 — mutate like any other session**

```sql
/deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
SELECT COUNT(*) FROM ddslab.customers;
/deepsec unset attributes.DDSLAB.LAB_CTX.department
SELECT region, sensitivity, deal_value FROM ddslab.customers;
/deepsec reset
SELECT region, sensitivity, deal_value FROM ddslab.customers;
```
Expect: `5` (RESTRICTED rows added); then `DEAL_VALUE` empty again (the
department came from the directory, `unset` sends the schema default `''`);
`reset` restores the login state → back to the `3` PUBLIC rows **with
`DEAL_VALUE` filled** (`network_zone` edit dropped, so the RESTRICTED rows
go; directory department back, so the finance column returns).

**Step 5 — negative: the END USER is unknown to the database**

```bash
quinsql exec "DROP END USER asmith" -p ORCLOCI-system
quinsql connect ORCLOCI-ad-obo
```
Expect: the directory login succeeds, the push is rejected (record the exact
ORA code — the guide expects the `DDS context rejected (…) — connected as
DDSLAB_APP without an end-user security context` shape with a hint naming
`CREATE END USER`), prompt `DDSLAB_APP@ORCLOCI-ad-obo`. `/quit`, then restore:
```bash
quinsql file examples/dds-lab/09_directory_end_user.sql -p ORCLOCI-system
```

**Step 6 — `/connect` re-login and `/quit`**

```sql
/connect ORCLOCI-ad-obo
/deepsec euc
/quit
```
Expect: `Directory bind … as asmith…` again (no cache for directories —
every connect binds), context re-attached, `/deepsec set` edits from before
the `/connect` kept (same-profile rule).

`☐ pass  ☐ fail — note: ______________________`

### AD scenario J on-behalf-of with password pool user

**Needs:** AD step 0; profile `ORCLOCI-ad-obo-pool`.

```bash
quinsql connect ORCLOCI-ad-obo-pool
```
```sql
SELECT SYS_CONTEXT('USERENV','SESSION_USER') su, SYS_CONTEXT('USERENV','AUTHENTICATION_METHOD') am FROM dual;
SELECT role_name FROM v$end_user_data_role ORDER BY 1;
SELECT COUNT(*) FROM ddslab.customers;
/deepsec clear
SHOW USER
/quit
```
Expect: `Connected to ORCLOCI-ad-obo-pool as asmith (directory, DDSLAB_POOL)`;
`XS$NULL` / `PASSWORD`; the same three roles as scenario I (the pool account
opens the session, the push carries the application token, so the request
for `DDSLAB_AD_WEST_ROLE` is authorised against `DDSLAB_APP`); `3`; after
`clear` the prompt is `DDSLAB_POOL@ORCLOCI-ad-obo-pool` and `USER is "DDSLAB_POOL"`.

`☐ pass  ☐ fail — note: ______________________`

### AD scenario K headless

```bash
quinsql exec "SELECT COUNT(*) FROM ddslab.customers" -p ORCLOCI-ad-obo; echo "exit=$?"
quinsql exec "SELECT COUNT(*) FROM ddslab.customers" -p ORCLOCI-ad-obo -v
```
Expect: `3`, `exit=0` — no prompt (password from the credential store) and
no bind / DDS lines, same as a local profile. With `-v`:
`Directory bind ldaps://ad2019.contoso.com:636 as asmith…` and
`DDS context attached (1 roles, 1 attributes)` on stderr first.

`☐ pass  ☐ fail — note: ______________________`
