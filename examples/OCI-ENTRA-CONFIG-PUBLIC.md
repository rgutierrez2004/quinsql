# QuinSQL — OCI IAM and Microsoft Entra ID Configuration

---

## Table of Contents

- [Overview](#overview)
- [What Gets Registered Where](#what-gets-registered-where)
- [OCI IAM (Identity Domains)](#oci-iam-identity-domains)
  - [1. Custom claim: group](#1-custom-claim-group)
  - [2. Database resource application](#2-database-resource-application)
  - [3. QuinSQL client application](#3-quinsql-client-application)
  - [4. Users and groups](#4-users-and-groups)
  - [5. Database side (OCI)](#5-database-side-oci)
  - [6. QuinSQL profile (OCI)](#6-quinsql-profile-oci)
- [Microsoft Entra ID](#microsoft-entra-id)
  - [1. Database app registration](#1-database-app-registration)
  - [2. App roles](#2-app-roles)
  - [3. QuinSQL client app registration](#3-quinsql-client-app-registration)
  - [4. Users and role assignments](#4-users-and-role-assignments)
  - [5. Database side (Entra)](#5-database-side-entra)
  - [6. QuinSQL profile (Entra)](#6-quinsql-profile-entra)
- [Value Map: IAM → Database → QuinSQL](#value-map-iam--database--quinsql)
- [Grant-Specific Requirements](#grant-specific-requirements)
- [On-Behalf-Of and In-App-Context: Sign-in Scope and Token Exchange](#on-behalf-of-and-in-app-context-sign-in-scope-and-token-exchange)
- [Troubleshooting](#troubleshooting)
- [Related Documents](#related-documents)

---

## Overview

[^ top](#table-of-contents)

Oracle Deep Data Security (DDS) authenticates end users and applications with
tokens issued by an external identity provider. Before a QuinSQL `oci` or
`entra` profile can sign in, three parties have to agree on a handful of
identifiers:

1. **The identity provider** (OCI IAM identity domain or Entra tenant) must
   know the database as an OAuth *resource* and QuinSQL as an OAuth *client*.
2. **The database** must trust the identity provider
   (`IDENTITY_PROVIDER_TYPE` + its config parameter) and map IAM groups /
   app roles and the client id to DDS data roles and an application identity.
3. **QuinSQL** needs the client id, client secret, database scope and
   issuer/tenant in the `[idp]` section of the profile TOML.

This document is the single place for steps 1 and 2 and for how their values
flow into step 3. It is written for QuinSQL as the registered client — QuinSQL
plays the role an application or MCP server would play in production, so the
redirect URI and the client-credentials grant below belong to QuinSQL itself.

The identifiers in the examples (`ORCLOCI`, `ORCLENTRA`, `DDS_WEST`,
`DDS_ALL`, `mary`, `peter`) are the ones used by the lab scripts in
`examples/dds-lab/`; `<db_host>` is the database server and `<client_host>`
the machine QuinSQL runs on. Replace them with your own.

---

## What Gets Registered Where

[^ top](#table-of-contents)

| Object | OCI IAM | Entra ID | Consumed by |
|---|---|---|---|
| Database as OAuth resource | Confidential application `OCIDB_Resource` with a **resource server** section (primary audience + scope `all`) | App registration `ENTRADB_Resource` with **Expose an API** (Application ID URI + scope `sessions:scope:connect`) | DB: `identity_provider_oauth_config.app_id` / `identity_provider_config.app_id` · QuinSQL: `db_scope` |
| QuinSQL as OAuth client | Confidential application (e.g. `OCIWEB_App`) with client configuration | App registration (e.g. `ENTRAWEB_App`) with a client secret | DB: `APPLICATION IDENTITY … MAPPED TO 'IAM_OAUTH_CLIENT_ID=…'` / `'AZURE_CLIENT_ID=…'` · QuinSQL: `client_id`, `client_secret` |
| Authorization groups | Identity-domain **groups** (`DDS_WEST`, `DDS_ALL`) surfaced through a custom `group` claim | **App roles** on the database registration (`DDS_WEST`, `DDS_ALL`) surfaced in the `roles` claim | DB: `DATA ROLE … MAPPED TO 'IAM_OAUTH_GROUP=…'` / `'AZURE_ROLE=…'` |
| End users | Domain users (`mary`, `peter`) in the groups | Tenant users assigned to the app roles | token `sub` / `preferred_username` |

---

## OCI IAM (Identity Domains)

[^ top](#table-of-contents)

All steps are in **OCI Console → Identity & Security → Domains → *your
domain***.

### 1. Custom claim: group

The database maps data roles to IAM groups through the `group` claim of the
**access token**. The identity domain does not emit group membership by
default; add a custom claim once per domain:

| Field | Value |
|---|---|
| Name | `group` |
| Expression | `$user.groups.*.display` |
| Mode | `always` |
| Token type | `AT` (access token) |
| All scopes | `true` |

QuinSQL reads the same claim at login (`/deepsec euc` shows it under
`claims.access_token.group`) and `eval` reports roles activated from it as
*token-mapped*.

### 2. Database resource application

**Default domain → Integrated Applications → Add application → Confidential Application**

| Field | Value |
|---|---|
| Name | `OCIDB_Resource` (any name) |
| Resource server | enable *Configure this application as a resource server now* |
| Primary audience | `https://<db-host>:<port>/<service>` — e.g. `https://<db_host>:1521/ORCLOCI` |
| Scope | name `all`, display name `Oracle DB full access`, description `Grants Oracle DB Deep Data Security context propagation` |
| Allow token refresh | toggle allow refresh token, value `604800` |
| Client configuration | *Configure this application as a client now*, grant type **Client Credentials** |

Record **three** identifiers — the database uses two different ones:

- **App ID** (application details page) → `<OCI_DB_APP_ID>` → `app_id` in
  `identity_provider_oauth_config`. The database compares it with the
  `resource_app_id` claim of every database-access token.
- **Client ID** (OAuth configuration tab) → `<OCI_DB_CLIENT_ID>` → username of
  the database's `DBMS_CREDENTIAL` (step 5)
- **Client secret** (OAuth configuration tab) → password of that credential

> App ID and Client ID are distinct values in OCI IAM. Putting the Client ID
> into `app_id` makes every token logon and context attach fail with
> `ORA-52602`-class "failed to verify claims" errors.

The full scope string is *primary audience + scope name* with no separator:
`https://<db_host>:1521/ORCLOCIall`. This is `db_scope` in the QuinSQL profile
and is what the client application below must be authorised for.

The primary audience must equal the `aud` the database expects for its own
host/port/service. A mismatch surfaces at logon as `ORA-52602`-class token
errors, not at `connect-save`.

### 3. QuinSQL client application

**Default domain → Integrated Applications → Add application → Confidential Application**

| Field | Value |
|---|---|
| Name | e.g. `OCIWEB_App` |
| Description | optional |
| Client configuration | *Configure this application as a client now* |
| Allowed grant types | **Authorization Code**, **Client Credentials**, **Refresh Token**; add **Device Code** if you intend to use `--grant device-code` |
| Allow non-HTTPS URLs | **checked** (QuinSQL's loopback callback is `http://`) |
| Redirect URL | `http://<callback_host>:<callback_port><callback_path>` — e.g. `http://<client_host>:5000/callback` (QuinSQL's default would be `http://localhost:8765/callback`; whichever you register must be mirrored by `callback_host`/`callback_port`/`callback_path` in the TOML) |
| Post-logout redirect URL | optional, not used by QuinSQL |
| Resource server (optional — only when `user_scope` is used for `in-app-context`) | enable *Configure this application as a resource server now* → primary audience `https://<client_host>/quinsql/`, scope name `access` → `user_scope` below |
| Token issuance policy → Authorized resources | **Specific**, toggle **Add resource**, then **Add scope** → `OCIDB_Resource` → tick `https://<db_host>:1521/ORCLOCIall` **and** the client's own `access` scope when `in-app-context` is used |

Record from the **OAuth configuration** tab:

- **Client ID** → `<OCI_CLIENT_APP_ID>` → `[idp] client_id`; also the value in
  `APPLICATION IDENTITY … MAPPED TO 'IAM_OAUTH_CLIENT_ID=<client id>'`
- **Client secret** → `[idp] client_secret` (moved to the credential store at
  `connect-save`)

> **The redirect URI must match exactly** (scheme, host, port, path). QuinSQL
> builds it from `callback_host`, `callback_port`, `callback_path`; if you
> change any of them in the TOML, update the OCI application too. OCI IAM does
> not accept a wildcard port.

Why QuinSQL needs *both* grants on the same client: Authorization Code (or
Device Code) signs the **end user** in; Client Credentials obtains the
**application's** database-access token. The same client id is therefore the
application identity the database sees in the end-user security context.

### 4. Users and groups

- **Groups**: create `DDS_WEST` and `DDS_ALL` (or your own names).
  The group *display name* is what the custom claim emits and what
  `IAM_OAUTH_GROUP=` matches — case-sensitively.
- **Users**: create `mary` (member of `DDS_WEST`), `peter` (member of
  `DDS_ALL`) and, for the negative test, a user in neither group.
- Users do not need to be assigned to either confidential application for
  the authorization-code or device-code grants unless the domain's sign-on
  policy requires it.

### 5. Database side (OCI)

Create the credential the database uses to fetch the domain's signing keys
— once per PDB, **as `SYS`** (the lab scripts never create it):

```sql
BEGIN
  DBMS_CREDENTIAL.CREATE_CREDENTIAL(
    credential_name => 'OCI_IAM_DOMAIN_DB_CRED$',
    username        => '<OCI_DB_CLIENT_ID>',         -- OCIDB_Resource CLIENT id (not the App ID)
    password        => '<OCIDB_Resource client secret>');
END;
/
```

> **Why SYS, not SYSTEM.** A credential is a schema object; the database looks
> for `SYS.OCI_IAM_DOMAIN_DB_CRED$`. Run as `SYSTEM` the block succeeds but
> creates `SYSTEM.OCI_IAM_DOMAIN_DB_CRED$`, which is never consulted — token
> logons then fail although `DBA_CREDENTIALS` lists the name. Connect as
> `SYS … AS SYSDBA` **inside the PDB** (container `ORCLOCI`, not the CDB root),
> e.g. a QuinSQL profile saved with `--user sys --sysdba
> --dsn //<db_host>:1521/orcloci`. The official DDS guide states the same
> ("run the following block as `SYS`").

**Credential already exists (`ORA-27477`)?** A PDB cloned from another PDB carries that
PDB's credential — same name, the *other* resource application's client id.
Token validation then fails against this PDB's resource application. Update
the two attributes in place, as `SYS`:

```sql
BEGIN
  DBMS_CREDENTIAL.UPDATE_CREDENTIAL('OCI_IAM_DOMAIN_DB_CRED$', 'USERNAME', '<OCI_DB_CLIENT_ID>');
  DBMS_CREDENTIAL.UPDATE_CREDENTIAL('OCI_IAM_DOMAIN_DB_CRED$', 'PASSWORD', '<OCIDB_Resource client secret>');
END;
/
SELECT owner, username FROM dba_credentials WHERE credential_name = 'OCI_IAM_DOMAIN_DB_CRED$';
```

### 6. Create QuinSQL profile (OCI)

Fill `examples/idp-config/oci-iam.toml`:

```toml
metadata_profile = "ORCLOCI-system"

[database]
access = "in-app-context"        # or direct-user | direct-app
                                 # ("on-behalf-of" not implemented for OCI IAM yet — the DB does not accept OCI OBO tokens yet)

[idp]
provider      = "oci"
issuer        = "https://idcs-<domain-id>.identity.oraclecloud.com"
client_id     = "<OCI_CLIENT_APP_ID>"
client_secret = "<client secret>"
db_scope      = "https://<db_host>:1521/ORCLOCIall"
user_scope    = "https://<client_host>/quinsql/access"   # client app's sign-in scope: required for on-behalf-of; optional for in-app-context (without it the end-user token carries the database audience — connect-save warns)
callback_host = "<client_host>"       # must match the registered redirect URL http://<client_host>:5000/callback
callback_port = 5000
callback_path = "/callback"
```

```
quinsql connect-save --name ORCLOCI-inapp --type oci --grant auth-code \
    --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> \
    --config examples/idp-config/oci-iam.toml
quinsql connect-test ORCLOCI-inapp
```

`connect-save` fetches `<issuer>/.well-known/openid-configuration` and fails
fast if the issuer is wrong; it does not validate the client id or scope —
those surface at the first sign-in.

---

## Microsoft Entra ID

[^ top](#table-of-contents)

All steps are in the **Microsoft Entra admin center → App registrations**. No
SQL is involved until step 5.

### 1. Database app registration

**New registration**

| Field | Value |
|---|---|
| Name | `ENTRADB_Resource` (any name) |
| Supported account types | Single tenant |

Record **Application (client) ID** → `<DB_APP_ID>` and **Directory (tenant)
ID** → `<TENANT_ID>`.

**Expose an API → Add an Application ID URI**

- Replace the default `api://` prefix with `https://<your-entra-domain>/`.
  Result: `https://<my_company>.onmicrosoft.com/<DB_APP_ID>` → record as
  `<DB_APP_ID_URI>`.
- The `https://` form yields the v1-style audience the database expects for
  `identity_provider_config.application_id_uri`; the `api://` form works only
  with v2 tokens and additional manifest changes, so use `https://`.

**Scopes defined by this API → Add a scope**

| Field | Value |
|---|---|
| Scope name, display and desc | `sessions:scope:connect` |
| Who can consent | Admins and users |

Full scope URI → `db_scope` in the QuinSQL profile:
`https://<your-entra-domain>/<DB_APP_ID>/sessions:scope:connect`.

### 2. App roles

On the **database** registration (`<DB_APP_ID>`) → **App roles** → add:

| Value | Display and Desc name | Allowed member types |
|---|---|---|
| `DDS_WEST` | Deep Sec WEST Sales Rep | Users/Groups |
| `DDS_ALL` | Deep Sec ALL Sales Manager | Users/Groups |

These values appear in the `roles` claim of tokens issued for
`<DB_APP_ID_URI>` and are what `DATA ROLE … MAPPED TO 'AZURE_ROLE=…'`
matches. QuinSQL shows them under `claims.access_token.roles`.

### 3. QuinSQL client app registration

**New registration**

| Field | Value |
|---|---|
| Name | e.g. `ENTRAWEB_App` |
| Redirect URI | platform **Web**, `http://localhost:<callback_port>/callback` — QuinSQL default `http://localhost:8765/callback` |

Record **Application (client) ID** → `<CLIENT_ID>`.

- **Certificates & secrets → New client secret** → expires 365 days → record the *value* →
  `<CLIENT_SECRET>`.
- **API permissions → Add a permission → APIs my organization uses →
  `ENTRADB_Resource` → Delegated → `sessions:scope:connect`**, then **Grant
  admin consent**.
- **Expose an API** → Application ID URI (the default `api://<CLIENT_ID>`
  is fine) → **Add a scope** `sessions:scope:connect` — the end user's
  sign-in scope for `on-behalf-of` / `in-app-context`. `user_scope` in the
  TOML uses the **GUID form** `<CLIENT_ID>/sessions:scope:connect`, not
  `api://…`: the refresh grant refuses a self-audience token unless the
  resource is the GUID (`AADSTS90009`). For two-token `on-behalf-of` and
  `in-app-context` additionally define the `DDS_WEST`/`DDS_ALL` **app
  roles** on this registration and assign the users on its enterprise
  application — the `end_user_token` reads its `roles` from here.
- **Authentication → Settings → Allow public client flows = Yes**
  if you intend to use `--grant device-code` (see
  [Grant-Specific Requirements](#grant-specific-requirements)).

Entra accepts plain `http://` **only for loopback** (`localhost`) redirect
URIs, which is exactly what QuinSQL uses, so no TLS certificate is needed for
QuinSQL's callback. Entra also allows any loopback *port*, so
`callback_port = 0` (random port) is valid for `entra` profiles.

The same registration serves both grants: Authorization Code / Device Code
for the end user, Client Credentials for the application's database-access
token. `<CLIENT_ID>` is therefore the value in
`APPLICATION IDENTITY … MAPPED TO 'AZURE_CLIENT_ID=<CLIENT_ID>'` — and, for
the IAM-authenticated pool-account variant, in
`CREATE USER … IDENTIFIED GLOBALLY AS 'AZURE_CLIENT_ID=<CLIENT_ID>'`
(`05b_iam_pool_account.sql`).

### 4. Users and role assignments

**Enterprise applications → `ENTRADB_Resource` → Users and groups → Add
user/group**:

- `mary` → `DDS_WEST` role
- `peter` → `DDS_ALL` role
- leave a third user (e.g. `hr_user`) unassigned for the negative test

Note: Assignment is on the *database* enterprise application, not on the QuinSQL
client registration. Select an existing user and assign the application role previously
created. When editing user, the role assigned is listed under Applications.

### 5. Database side (Entra)

No `DBMS_CREDENTIAL` is needed for Entra; the database validates tokens
against the tenant's public keys.

### 6. QuinSQL profile (Entra)

Fill `examples/idp-config/entra-id.toml`:

```toml
metadata_profile = "ORCLENTRA-system"

[database]
access = "on-behalf-of"          # or direct-user | direct-app | in-app-context

[idp]
provider      = "entra"
tenant_id     = "<TENANT_ID>"
client_id     = "<CLIENT_ID>"
client_secret = "<CLIENT_SECRET>"
db_scope      = "https://<your-entra-domain>/<DB_APP_ID>/sessions:scope:connect"
user_scope    = "<CLIENT_ID>/sessions:scope:connect"   # GUID form — NOT api://… (AADSTS90009 on refresh)
# obo_form    = "single-token"   # default; "two-token" also sends the end-user token
callback_host = "localhost"
callback_port = 8765             # 0 = random loopback port (Entra only)
```

```
quinsql connect-save --name ORCLENTRA-obo --type entra --grant device-code \
    --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> \
    --config examples/idp-config/entra-id.toml
quinsql connect-test ORCLENTRA-obo
```

The client-credentials scope is derived from `db_scope` by replacing the last
path segment with `.default`
(`https://<your-entra-domain>/<DB_APP_ID>/.default`); set `app_scope`
explicitly only if your registration differs.

---

## Value Map: IAM → Database → QuinSQL

[^ top](#table-of-contents)

| Value | OCI IAM source | Entra ID source | `examples/dds-lab/lab_env.sql` | Database parameter / DDL | QuinSQL TOML |
|---|---|---|---|---|---|
| Tenant / domain | identity domain URL (`https://idcs-….identity.oraclecloud.com`) | Directory (tenant) ID | `oci_domain_url` / `entra_tenant_id` | `identity_provider_oauth_config.domain_url` / `identity_provider_config.tenant_id` | `issuer` / `tenant_id` |
| Database app id | `OCIDB_Resource` **App ID** | `ENTRADB_Resource` Application (client) ID | `oci_db_app_id` / `entra_db_app_id` | `identity_provider_oauth_config.app_id` / `identity_provider_config.app_id` | — |
| Database client id (OCI only) | `OCIDB_Resource` **Client ID** | — | — | `DBMS_CREDENTIAL` username (`SYS.OCI_IAM_DOMAIN_DB_CRED$`) | — |
| Database app URI | — | Application ID URI (`https://<domain>/<DB_APP_ID>`) | `entra_db_app_id_uri` | `identity_provider_config.application_id_uri` | — (prefix of `db_scope`) |
| Database scope | primary audience + `all` | Application ID URI + `/sessions:scope:connect` | — | — | `db_scope` |
| Client sign-in scope | `OCIWEB_App` resource-server primary audience + `access` | `ENTRAWEB_App` Application (client) ID + `/sessions:scope:connect` (GUID form) | — | — | `user_scope` |
| QuinSQL client id | `OCIWEB_App` client ID | `ENTRAWEB_App` Application (client) ID | `oci_client_id` / `entra_client_id` | `APPLICATION IDENTITY … MAPPED TO 'IAM_OAUTH_CLIENT_ID=…'` / `'AZURE_CLIENT_ID=…'` | `client_id` |
| QuinSQL client secret | client application secret | client secret value | — | — | `client_secret` (→ credential store) |
| Role group WEST / ALL | group display names | app-role values | `role_west` / `role_all` | `DATA ROLE … MAPPED TO 'IAM_OAUTH_GROUP=…'` / `'AZURE_ROLE=…'` | — (seen in `claims`) |
| Redirect URI | client application Redirect URL | client registration Web redirect URI | — | — | `callback_host`/`callback_port`/`callback_path` |

Only the database-side values live in `lab_env.sql`; QuinSQL never reads
that file.

---

## Grant-Specific Requirements

[^ top](#table-of-contents)

| `--grant` | OCI IAM | Entra ID |
|---|---|---|
| `auth-code` | **Authorization Code** + **Refresh Token** grant types; redirect URL registered exactly; *Allow non-HTTPS URLs* | Web redirect URI `http://localhost:<port>/callback` (loopback http is allowed); delegated permission with admin consent |
| `device-code` | **Device Code** grant type enabled on the client application (IDCS has no device endpoint in discovery; QuinSQL uses `<issuer>/oauth2/v1/device` and gets `invalid_request` until the grant is enabled) | **Allow public client flows = Yes**; otherwise the final exchange fails with the misleading `AADSTS7000218 … must contain client_secret` even when the secret is sent |
| `client-credentials` | **Client Credentials** grant type; the client authorised for the database scope | the client-credentials scope `<…>/.default`; `direct-app` only |
| Refresh / silent renewal | **Refresh Token** grant type (default `refresh_tokens = true` adds `offline_access`) | `offline_access` is granted implicitly for delegated flows |

All end-user grants also need **Client Credentials** on the same client:
QuinSQL obtains the application's own token with it — the session logon
credential for `on-behalf-of`/`in-app-context` without `pool_user`, and
the `database_access_token` for `in-app-context` and `direct-app`.

---

## On-Behalf-Of and In-App-Context: Sign-in Scope and Token Exchange

[^ top](#table-of-contents)

This section records A-what the official Deep Data Security documentation prescribes for
the two "connect through an application" patterns, B-the IAM additions
each provider needs, and C-the QuinSQL settings that drive them.

### What the official documentation prescribes

Source: *Oracle Deep Data Security Configuration Guide → Application
Registrations, Users, and Roles → Data Access Patterns* (release 26). The
two patterns are quoted by their prerequisite and runtime steps; nothing
below adds to them.

**Applications or AI Agents Access the Database on Behalf of End Users**

- *Prerequisite (IAM):* the **database** is registered as the OAuth resource
  **with the roles** (`employee`, `manager`); the end user is assigned those
  roles; the application is configured to act on behalf of the end user.
- *Step 1:* the end user signs in to the application and receives a token
  **scoped to the application**.
- *Step 2:* the application presents that token as an **assertion**, with
  its own credentials, and receives an **OBO token**. The OBO token *is* the
  `database_access_token`; its `sub` is the **end user**.
- *Step 3:* the application connects with the OBO token. In the two-token
  form it also passes the end-user token *for role resolution*. The
  single-token form sends only the OBO token, which the database then uses
  for both authentication and authorization.
- *Step 4:* the database activates the data roles that correspond to the end
  user's IAM roles. "The application itself does not define or control the
  roles."

**End Users Operate in the Context of an Application or AI Agent**

- *Prerequisite (IAM):* the database is registered as the OAuth resource;
  the **application** is registered **with the roles** (`employee`,
  `manager`); the end user is assigned those roles; the application is
  granted access to the database resource.
- *Step 1:* the end user signs in to the application and receives a token
  **scoped to the application**, which includes the user's roles.
- *Step 2:* the application obtains its own `database_access_token` by
  **client credentials** (`sub` = the application).
- *Step 3:* the application connects with its own token and forwards the
  end-user token as the assertion of the end user's identity and roles.
- *Step 4:* the database activates the end user's data roles **plus** the
  roles granted to the application identity.

Both patterns: the connection may be a password-authenticated pool account
or a direct logon as the application identity; attachment and enforcement
are identical.

### The sign-in audience

For `access = "on-behalf-of"` and `access = "in-app-context"` with
`[idp] user_scope` set, the end user signs in to the **QuinSQL client
application**, not to the database — the token's `aud` is the client:

| `access` | End-user sign-in scope | Token audience |
|---|---|---|
| `direct-user` | `db_scope` | the database |
| `on-behalf-of` | `user_scope` (required) | the QuinSQL client |
| `in-app-context` | `user_scope` when set, else `db_scope` | the QuinSQL client, else the database |
| `direct-app` | — (no end user signs in) | — |

A cached sign-in issued for the other audience is discarded at connect:
`cached sign-in was issued for a different audience — signing in again`.

`user_scope` is **required** for `on-behalf-of` (the exchange needs a
client-audience assertion — `connect-save` fails without it) and
**optional** for `in-app-context`: without it the `end_user_token`
carries the **database** audience — what the Oracle sample portals send;
the database accepts both. On Entra the end user's roles then come from
the database registration (no roles needed on the client), and
`connect-save` prints a warning. `/deepsec euc` reports which applies as
`session.end_user_token_audience`. `user_scope` must differ from
`db_scope`, and is reported as ignored (a warning, not an error) on
`direct-user` / `direct-app`. `app_scope` keeps its meaning — the
client-credentials scope for the application's own database-access token.

### What each pattern sends

| | `on-behalf-of` single-token | `on-behalf-of` two-token | `in-app-context` | `direct-user` | `direct-app` |
|---|---|---|---|---|---|
| Sign-in audience | client (`user_scope`) | client (`user_scope`) | client (`user_scope`; database when unset) | database (`db_scope`) | database (`app_scope`, client credentials — no end user signs in) |
| Token exchange | jwt-bearer → OBO token | jwt-bearer → OBO token | none | none | none |
| `database_access_token` subject | **end user** (OBO) | **end user** (OBO) | **application** (client credentials) | — (the end-user token is the logon) | **application** (client credentials; it is the logon token) |
| `end_user_token` sent | **no** | yes (`aud` = client) | yes (`aud` = client) | yes — as the logon token (`aud` = database); no context payload is attached | **no** (no end user) |
| End-user roles read from | the OBO token | the `end_user_token` | the `end_user_token` | the logon (end-user) token | the application's logon token (its IAM roles mapped to data roles) plus the data roles granted directly to the application identity |
| Session logon | client-credentials token (or `pool_user`) | client-credentials token (or `pool_user`) | client-credentials token (or `pool_user`) | the end-user token | the client-credentials token |

The real differences between on-behalf-of and in-app-context are therefore two: the
**subject of `database_access_token`** (end user vs application) and
**which token the end user's roles come from** (the OBO token in
single-token form, the `end_user_token` otherwise).

The Deep Data Security guide's note under the on-behalf-of pattern is the operative rule:
the connection is a pool account or an application-identity logon with
the application's own database-access token; the context is attached on
top, identically in both cases.

### `obo_form`: single-token vs two-token

`[database] obo_form = "single-token" | "two-token"` — valid only with
`access = "on-behalf-of"` (`connect-save` rejects it otherwise). Default is
`single-token`.

- **single-token** — the pushed context carries **only**
  `database_access_token` (the OBO token); the database derives the
  end-user identity *and* the mapped roles from it. No app roles are needed
  on the client registration.
- **two-token** — the context also carries `end_user_token`; roles are
  resolved from it, so the `DDS_*` app roles must additionally be defined
  on the **QuinSQL client** registration and the users assigned there.

Requires **database 23.26.4 or later**: on 23.26.3 the single-token attach
fails with `ORA-52600: Invalid inputs provided for creation of end-user
security context: Neither user token nor username provided` (QuinSQL then
connects as the session account without a context and reports it).

### Entra on-behalf-of exchange

1. The end user signs in with `user_scope` — the scope exposed on the
   QuinSQL app registration (`ENTRAWEB_App` → *Expose an API*).
2. QuinSQL exchanges that token at the tenant token endpoint:
   `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer`,
   `assertion=<user access token>`, `requested_token_use=on_behalf_of`,
   `scope=<db_scope> offline_access`, client id + secret. The notice
   `Exchanging sign-in for a database token (on behalf of)…` is
   printed once per exchange; a reused token prints `Using cached
   on-behalf-of token` instead.
3. The OBO token's claims: `aud` = the database Application ID URI,
   `sub` = the end user (Entra pairwise subject; `oid`/`upn` identify the
   user), `appid` = the QuinSQL client, `roles` = the user's app roles on
   the **database** registration.

The client-credentials token is still obtained and remains the **session
logon credential** when there is no `pool_user`; `/deepsec euc` shows it
under `claims.logon_token`, the OBO token under `claims.app_token`, and
`status.session.payload_form` reports `single-token` / `two-token` /
`database-user` / `application-only` (`direct-app`). The OBO token is cached and renewed silently (the sign-in
is refreshed first, then re-exchanged; notice `database-access token
(on-behalf-of) renewed (expires in Nm)`). `connect-test` prints two claim
blocks: `Application token (session logon):` and
`On-behalf-of token (database_access_token):`.

### IAM additions per provider

**Entra ID** — on the QuinSQL client registration (`ENTRAWEB_App`):

- **Expose an API** → Application ID URI (the default `api://<client-id>`
  is fine) → **Add a scope**, name `sessions:scope:connect`.
- `user_scope` must use the **GUID form** `<client-id>/sessions:scope:connect`,
  **not** `api://<client-id>/…`. The auth-code sign-in accepts both, but
  the refresh grant refuses a self-audience token unless the resource is
  the GUID: `AADSTS90009 … requesting a token for itself … GUID based App
  Identifier` — and a silent renewal then forces a re-sign-in.
- The existing delegated `sessions:scope:connect` permission on
  `ENTRADB_Resource` with admin consent is what the OBO grant exchanges
  into — already required.
- **single-token needs no app roles on the client registration** — the end
  user's roles come from `ENTRADB_Resource` via the OBO token. For
  **two-token** and for **in-app-context**, the `DDS_*` app roles must
  *also* be defined on the client registration and users assigned there
  (the `end_user_token` is issued for the client, so its `roles` claim is
  read from the client's app roles).

**OCI IAM** — on the QuinSQL client application (`OCIWEB_App`):

- Enable the **resource server** section: primary audience
  `https://<client_host>/quinsql/` (any URI the domain accepts) with
  a scope named `access` → `user_scope = "https://<client_host>/quinsql/access"`.
- Under *Token issuance policy → Authorized resources* the client must be
  authorised for that scope **alongside** the database scope.
- No changes to groups: the custom `group` claim is emitted on every
  access token (*All scopes = true*), independent of audience.
- **`access = "on-behalf-of"` is not implemented for OCI IAM yet** —
  `connect-save --type oci` rejects it:
  `access = "on-behalf-of" is not supported with OCI IAM yet: the
  database does not accept OCI-issued on-behalf-of tokens (RFC 8693 token
  exchange) on this release and QuinSQL does not implement that exchange,
  so the database-access token could only be the application's own. Use
  access = "in-app-context", or an identity provider with an on-behalf-of
  grant (Entra ID)`.
  `in-app-context` works unchanged. Directory (`ad`/`ldap`) profiles are
  unaffected — their on-behalf-of is the database-managed `END USER`
  two-tuple.

  OCI IAM **does** offer a delegation exchange, but not the one QuinSQL
  implements: the jwt-bearer
  grant QuinSQL sends for Entra is, on OCI, a client-signed user assertion
  (impersonation), and the "On behalf of" allowed operation only affects
  IDCS admin scopes — those two are correctly ruled out. What OCI IAM has
  instead is **RFC 8693 token exchange**
  (`grant_type=urn:ietf:params:oauth:grant-type:token-exchange`,
  `subject_token=<end-user access token>`, `subject_token_type=jwt`,
  `scope=<database scope>`, posted by the client app with its own
  credentials). The result is a genuine on-behalf-of token — `sub` = the
  end user, `sub_type: user`, `aud` = the database, `gtp: "te"`, the
  `group` claim included — i.e. exactly the `database_access_token` the
  single-token form needs. The token exchange is generally available on
  OCI IAM and OBO tokens can be minted today, but **database release
  23.26.4 does not yet accept an OCI-issued OBO token** as
  `database_access_token`. Prerequisites on the IAM side:
  - an **Identity Propagation Trust** must exist in the domain
    (`POST <domain_url>/admin/v1/IdentityPropagationTrusts`, `type: JWT`,
    `subjectType: User`, `subjectClaimName: sub`, `allowImpersonation:
    false`, the domain's `SigningCert/jwk` as `publicKeyEndpoint`, the
    client app's `client_id` in `oauthClients`). Creating it needs the
    Identity Domain Administrator role once, at setup — not at runtime;
  - the client app is both OAuth client and resource server (primary
    audience + sign-in scope → `user_scope`, as above), and is authorised
    for the database scope.

  Supporting it in QuinSQL would only change the provider-specific
  exchange step (token-exchange grant instead of jwt-bearer; payload,
  cache and database side unchanged), and it waits for a database release
  that accepts OCI OBO tokens. Until then `in-app-context` is the OCI
  pattern.

### Application-identity roles apply in every pattern

"Data access is based entirely on end-user authorization" (the
on-behalf-of claim) is **not enforced by the database**. In every configuration —
single-token, two-token, application logon, password pool user — the
application identity's **enabled** roles are active and its **granted**
roles can be requested with `/deepsec set data_roles+=…` and apply. The
database resolves the application identity from the token's `appid`
(`AZURE_CLIENT_ID=`), which every Entra token carries — the OBO token
included. on-behalf-of limits access to the user's authorization only when
the application identity holds no data roles — a configuration
consequence, not an enforcement.

---

## Troubleshooting

[^ top](#table-of-contents)

| Symptom | Cause | Fix |
|---|---|---|
| `connect-save` fails at IdP discovery | wrong `issuer` / `tenant_id` | OCI: the identity-domain URL without a path; Entra: tenant GUID (QuinSQL derives `https://login.microsoftonline.com/<tenant_id>/v2.0`) |
| Browser shows *redirect URI mismatch* | callback not registered exactly | compare `http://<callback_host>:<callback_port><callback_path>` with the registration; OCI needs *Allow non-HTTPS URLs* |
| OCI device code → `invalid_request` | Device Code grant type not enabled | enable it on the client application |
| Entra device code → `AADSTS7000218` | public client flows disabled | Authentication → Advanced settings → *Allow public client flows = Yes* |
| `ORA-52602 … Token does not have application client ID` | the user token was used where the application token is expected | `on-behalf-of`/`in-app-context` need `client_secret`; check the Client Credentials grant on the client |
| Token accepted but no data roles active | group/app-role name does not match `MAPPED TO` | OCI: custom `group` claim present on **AT**, group *display name* matches case-sensitively; Entra: app role **value** (not display name) matches, user assigned on the database enterprise application |
| `/deepsec euc` shows no `group` / `roles` claim | OCI custom claim missing or scoped; Entra user not assigned | step 1 (OCI) / step 4 (Entra) |
| OCI logon fails although the token looks right | `OCI_IAM_DOMAIN_DB_CRED$` missing or wrong | step 5 (OCI); `01_idp_switch.sql oci` prints a reminder when it is absent |
| `access = "on-behalf-of" is not supported with OCI IAM` at `connect-save` | the database (23.26.4) does not accept OCI-issued OBO tokens yet, and QuinSQL has no OCI token-exchange step | use `access = "in-app-context"` on OCI profiles; OBO today requires Entra (or a directory profile) |
| `AADSTS90009 … requesting a token for itself … GUID based App Identifier` on silent renewal | `user_scope` written as `api://<client-id>/…` | use the GUID form `<CLIENT_ID>/sessions:scope:connect` — the auth-code sign-in accepts `api://`, the refresh grant does not |
| `ORA-52600 … Neither user token nor username provided` on context attach | `obo_form = "single-token"` (the default) on a database older than 23.26.4 | apply the 23.26.4 RU, or use `obo_form = "two-token"` |
| Cached sign-in discarded: `…issued for a different audience — signing in again` | the profile's `access` (or the config's scope) changed since sign-in | expected — sign in again; the new token is issued for `user_scope` |
| Works for `entra`, fails after switching to `oci` (or back) | one provider active at a time | rerun `01_idp_switch.sql` for the provider under test; `08_verify.sql` shows which one is active |

---

## Related Documents

[^ top](#table-of-contents)

- `examples/idp-config/oci-iam.toml`, `examples/idp-config/entra-id.toml` — profile templates
- `examples/dds-lab/lab_env.sql`, `01_idp_switch.sql`, `03_direct_user_logon.sql`, `04_application_identity.sql` — database side
