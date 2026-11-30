# QuinSQL — Deep Data Security (DDS) and External Identity

[← Back to User Guide](USERGUIDE.md)

---

## Table of Contents

- [Overview](#overview)
- [Prerequisites](#prerequisites)
- [The Four Data Access Patterns](#the-four-data-access-patterns)
  - [direct-user](#direct-user)
  - [direct-app](#direct-app)
  - [on-behalf-of](#on-behalf-of)
  - [in-app-context](#in-app-context)
- [Supported Identity Providers and Directories](#supported-identity-providers-and-directories)
- [Creating Profiles](#creating-profiles)
  - [connect-save with an external type](#connect-save-with-an-external-type)
  - [Profile TOML reference](#profile-toml-reference)
  - [What connect-save verifies](#what-connect-save-verifies)
  - [connect-test](#connect-test)
  - [Connect flags: --fresh, --login, --no-browser](#connect-flags---fresh---login---no-browser)
  - [The --dds context file](#the---dds-context-file)
- [The End-User Context: /deepsec euc](#the-end-user-context-deepsec-euc)
- [Changing the Context: set, unset, reset, clear](#changing-the-context-set-unset-reset-clear)
- [Evaluating Effective Access: /deepsec eval](#evaluating-effective-access-deepsec-eval)
- [Directory-Backed End Users (LDAP / AD)](#directory-backed-end-users-ldap--ad)
- [Token Lifetime and Renewal](#token-lifetime-and-renewal)
- [Headless Use](#headless-use)
- [Safety and Audit](#safety-and-audit)
- [Troubleshooting](#troubleshooting)
- [Related Documents](#related-documents)

---

## Overview

[^ top](#table-of-contents)

Oracle AI Database 26ai **Deep Data Security** (release 23.26+) moves row- and column-level
authorization out of the application and into the database. An application
authenticates its end user with an identity provider (IAM system) or a
directory (LDAP/AD), hands the database a **database-access token** plus the
end-user identity, and the database resolves the rest itself: **data roles**
granted to the end user or the application identity activate
**data grants** — privileges on objects, optionally narrowed by a
`PREDICATE` that reads **attributes** of an **end-user security context**
(region, department, network zone…). There is no schema account and no
password for the end user.

Until now the only way to see what a given end user actually gets was to
write an application that does all of that. **QuinSQL is the application.**
It speaks the same wire protocol a real app speaks — the driver authenticates,
opens the session and pushes the end-user security context exactly as your
code would — so a DBA or developer can sign in as the end user, inspect the
exact context the database receives, change roles and attributes on the fly,
and evaluate effective access without deploying anything.

Why this matters:

- **Analyse** — `/deepsec euc` shows the complete context document (identity,
  data roles, attributes, provenance) the session is working under.
- **Stress-test** — `/deepsec set|unset|reset|clear` mutates the context in
  place and re-pushes it; negative cases (missing grants, refused roles) are
  exercised from the same session.
- **Evaluate** — `/deepsec eval` answers "what can this user actually do"
  with the roles the database really activated and the concrete grants
  behind every reachable object.
- **Explain** — `/deepsec eval --explain` turns that output into a
  plain-language narrative (with the `ai` feature).
- **Audit** — every context push is a policy-gated, audited operation, like
  every other statement QuinSQL runs.

---

## Prerequisites

[^ top](#table-of-contents)

- **Oracle 23.26.4+ with Deep Data Security** on the PDB (`connect-save` checks the
  version); the `single-token` on-behalf-of form needs **23.26.4+**.
- An **identity provider bound to the PDB** (`IDENTITY_PROVIDER_TYPE` — OCI
  IAM or Microsoft Entra ID) and an application registration whose
  `client_id`/`client_secret` QuinSQL uses for the database-access token.
- A **local DBA-level profile** for dictionary reads (`metadata_profile` in
  the `--config` TOML — e.g. `SYSTEMpro`). External users cannot read the
  `DBA_*`/`V$` DDS views; `/deepsec eval` and the save-time checks go
  through this profile.
- **TCPS.** Token logon is TLS-only; `connect-save` refuses a non-TCPS DSN.
  If the server certificate is not in the OS trust store, point
  `--wallet-path` at a directory containing it as `ewallet.pem`.
- For LDAP/AD: a reachable directory (`ldap://` or `ldaps://`) and a
  `CREATE END USER <name>` in the database for each end user.
- Optional lab: `examples/dds-lab/` builds a complete DDS playground (schema
  `DDSLAB`, roles, grants, policies, IdP switch, directory end user).
  `IDP-DDS-OCI-TEST.md`, `IDP-DDS-ENTRA-TEST.md` and `IDP-DDS-AD-TEST.md`
  walk it end to end for OCI IAM, Entra ID and AD.

---

## The Four Data Access Patterns

[^ top](#table-of-contents)

`[database] access` in the profile's `--config` TOML selects which of the
four DDS data-access patterns the profile implements (DDS guide).
The value is **required — there is no default and no alias**.

| `access` | Session credential | Who the DB session is | `database_access_token` subject | End-user token sent | `/deepsec` |
|---|---|---|---|---|---|
| `direct-user` | the end user's token | the IdP user (lightweight session) | — (the token is the logon) | — | `euc`, `eval` only |
| `direct-app` | the app token | the application identity | the application | — | all (application-only context) |
| `on-behalf-of` | the app token, or `pool_user`/password | the application identity / pool account | **the end user** (OBO exchange) | only in `two-token` form | all |
| `in-app-context` | same as `on-behalf-of` | same | **the application** (client credentials) | always | all |

How the session is *opened* is independent of how the user was
*authenticated* — and it decides whether an end-user security context can be
attached at all.

### direct-user

[^ top](#table-of-contents)

The end user's own token opens the session (`AUTH_TOKEN`). The session is a
lightweight `XS$NULL` session whose roles come entirely from the token's
claims (`IAM_OAUTH_GROUP=` / `AZURE_ROLE=` mappings). The database refuses a
replacement security context on such a session (`ORA-46086`), so `set`,
`unset`, `reset` and `clear` are refused:

```
refused: a direct end-user session cannot receive a replacement security context (ORA-46086) — use a profile with access = "on-behalf-of" or "in-app-context"
```

`euc` and `eval` still work — this is the pattern for observing a real
end-user logon. oci/entra only (a directory login has no token identity).

### direct-app

[^ top](#table-of-contents)

The application's client-credentials token opens the session; the session is
the `APPLICATION IDENTITY` (or an IAM-authenticated global user mapped to
the `client_id`). There is no end user, so the context it can push is
*application-only*: just `database_access_token` plus `data_roles` (bounded
by the application identity's grants) and `attributes` — a `--dds` file and
`set`/`unset`/`reset`/`clear` work as on the mediated patterns.
`euc` reports `session.payload_form = "application-only"`. Requires
`--grant client-credentials`. Use it for service/agent-style profiles.

### on-behalf-of

[^ top](#table-of-contents)

The most useful pattern for interactive work — and **Entra-only** for the
token forms today: OCI IAM can mint on-behalf-of tokens (RFC 8693 token
exchange, behind an Identity Propagation Trust in the domain), but the
database (DBRU 23.26.4) does not accept them yet and QuinSQL does not
implement that exchange, so `connect-save --type oci` with
`access = "on-behalf-of"` is rejected
(`access = "on-behalf-of" is not supported with OCI IAM yet …` — use
`in-app-context` there). `ldap`/`ad` profiles use the same `access` value
for the database-managed `END USER` two-tuple and are unaffected.

For `oci`/`entra` the end user signs in **to the QuinSQL client**, not to
the database — the sign-in scope is `[idp] user_scope` (required; the
token's `aud` is the client). QuinSQL then exchanges that token at the
IdP's token endpoint (jwt-bearer grant, `requested_token_use=on_behalf_of`
on Entra) for an **OBO token** whose `sub` is the end user and whose `aud`
is the database — that token *is* the `database_access_token`. The
client-credentials token is still fetched, but only as the session logon
credential (when there is no `pool_user`); `/deepsec euc` shows it under
`claims.logon_token`.

`[database] obo_form` selects the wire shape (default `single-token`):

- **`single-token`** — the pushed context carries only
  `database_access_token`; the database derives identity *and* roles from
  it. Requires **DB 23.26.4+** (earlier fails the attach with `ORA-52600 …
  Neither user token nor username provided`).
- **`two-token`** — the context also carries `end_user_token`; roles are
  then resolved from it (the `DDS_*` app roles must additionally be on the
  client registration).

Note: the application identity's own enabled data roles are active in
every pattern — see the finding under
[in-app-context](#in-app-context). on-behalf-of limits access to the end
user's authorization only when the application identity holds no data
roles.

### in-app-context

[^ top](#table-of-contents)

Same session credential and context push as `on-behalf-of`, with two real
differences: the `database_access_token` is the client-credentials token
(`sub` = the application), and the `end_user_token` — the sign-in token —
always accompanies it. `user_scope` is **optional** here: when set, the
end-user token's `aud` is the QuinSQL client (the documented shape); when
absent it is the database (what the Oracle sample portals send — the
database accepts both, `connect-save` warns, and `/deepsec euc` shows
`session.end_user_token_audience`). The end user's roles are read from
that token: on Entra with a client audience the `DDS_*` app roles must be
defined on the **QuinSQL client** registration (users assigned on its
enterprise application); with a database audience they come from the
database registration instead — no roles needed on the client. On OCI
nothing extra is needed either way — the custom `group` claim is emitted
on every access token regardless of audience.

In every configuration — single-token, two-token, application logon, password pool
user — the application identity's enabled roles are active and its granted
roles can be requested with `/deepsec set data_roles+=…` and apply (the
database resolves the application identity from the token's `appid`,
which every Entra token carries). The differences between on-behalf-of and in-app-context
are the subject of `database_access_token` and which token the end user's
roles come from — not an authorization boundary.

Wire shapes, oci/entra (mediated patterns):

```
                        on-behalf-of · single-token          on-behalf-of · two-token
user sign-in ──► user token (aud = client) ──► OBO exchange ──► push: { database_access_token = OBO (sub = user),
                                                                      data_roles[], attributes{} }
                                                                   or { + end_user_token }  (two-token)

in-app-context:    push: { end_user_token (aud = client), database_access_token = app token,
                           data_roles[], attributes{} } ──► Oracle 26ai
```

---

## Supported Identity Providers and Directories

[^ top](#table-of-contents)

| Provider | `--type` | Identity | Groups → roles | Attributes | Token renewal | `pool_user` | `on-behalf-of` token exchange |
|---|---|---|---|---|---|---|---|
| OCI IAM (Identity Domains) | `oci` | user token | `IAM_OAUTH_GROUP=` claims | claims | refresh token (`offline_access`) | yes | **no** — use `in-app-context` |
| Microsoft Entra ID | `entra` | user token | `AZURE_ROLE=` / `AZURE_GROUP=` claims | claims | refresh token | yes | yes (jwt-bearer OBO) |
| LDAP (OpenLDAP-style) | `ldap` | directory bind → END USER two-tuple | `group_to_role` / `role_map` mapping | `attribute_map` | n/a — rebind every connect | yes | n/a — END USER two-tuple |
| Active Directory | `ad` (`msad` alias) | directory bind → END USER two-tuple | same + primary group + nested `memberOf` | `attribute_map` | n/a — rebind every connect | yes | n/a — END USER two-tuple |

---

## Creating Profiles

[^ top](#table-of-contents)

### connect-save with an external type

[^ top](#table-of-contents)

External profiles take `--type` and `--config` (a TOML file holding
`[database]`, `[idp]` and — for directories — `[directory]`); `oci`/`entra`
additionally take `--grant` and never take `--user`, while `ldap`/`ad` take
`--user` (the directory login) and reject `--grant`. Unknown TOML keys are
errors, so typos surface at save time.

```bash
quinsql connect-save --name ORCLOCI-inapp --type oci --grant auth-code \
    --dsn tcps://<db_host>:2484/ORCLOCI --config oci-iam.toml

quinsql connect-save --name ORCLENTRA-obo --type entra --grant device-code \
    --dsn tcps://<db_host>:2484/ORCLENTRA --wallet-path ~/.quinsql/wallets/<db_host> \
    --config entra-id.toml

quinsql connect-save --name ORCLOCI-ad-obo --type ad --user asmith \
    --dsn tcps://<db_host>:2484/ORCLOCI --wallet-path ~/.quinsql/wallets/<db_host> \
    --config ad-contoso.toml
```

Ready-to-edit templates live in `examples/idp-config/` (`oci-iam.toml`,
`entra-id.toml`, `ad-contoso.toml`). Trimmed OCI example (`access =
"on-behalf-of"` is rejected on OCI — it has no OBO exchange; on Entra use
`on-behalf-of` plus a `user_scope` in GUID form
`<client-id>/sessions:scope:connect` and optionally `obo_form`; every
key is listed in [Profile TOML reference](#profile-toml-reference)):

```toml
metadata_profile = "ORCLOCI-system"      # local profile for dictionary reads — required

[database]
access = "in-app-context"         # required: one of the four patterns
# pool_user = "ddslab_pool"       # optional; password prompted, kept in the keyring

[idp]
provider      = "oci"
issuer        = "https://idcs-<id>.identity.oraclecloud.com"
client_id     = "2b68542e..."
client_secret = "..."                 # moved to the credential store at save time
db_scope      = "https://<db_host>:1521/ORCLOCIall"
user_scope    = "https://<client_host>/quinsql/access"   # client app's own sign-in scope — required for on-behalf-of / in-app-context
callback_port = 8765                # auth-code: must match the registered redirect URI
```

Secrets (`client_secret`, `pool_password`, directory passwords) are never
persisted in `profiles.db`: `connect-save` moves them to the credential
store and prints `Secrets were moved to the credential store — you can
delete <file> now.` Password prompts (no echo): the directory user password
and the `bind_dn` service password for `ldap`/`ad`; the `pool_user` DB
password when `pool_user` is set.

### Profile TOML reference

[^ top](#table-of-contents)

Every key accepted in the `--config` file. Any other key — including a
misspelt one, or a password key in `[directory]` — is an error at
`connect-save`. "Required" is checked at save time; keys without a default
are simply absent from the profile when omitted.

**Top level**

| Key | Required | Default | Description |
|---|---|---|---|
| `metadata_profile` | yes | — | Name of an existing `local` profile used for privileged dictionary reads (`/deepsec eval`, the connect-save prerequisite checks). |

**`[database]`**

| Key | Required | Default | Description |
|---|---|---|---|
| `access` | yes | — | Data access pattern: `direct-user` \| `direct-app` \| `on-behalf-of` \| `in-app-context`. `direct-app` requires `--grant client-credentials` and vice versa; `direct-user` is invalid for `ldap`/`ad`; `on-behalf-of` is refused for `oci` (use `in-app-context`). |
| `obo_form` | no | `single-token` | Payload form for `access = "on-behalf-of"` only (an error with any other pattern). `single-token`: the context carries only the OBO `database_access_token`, identity and roles come from it (database 23.26.4+). `two-token`: the context also carries the `end_user_token`, roles are resolved from it. |
| `pool_user` | no | — | Password-authenticated pool account that opens the session instead of the application token. Only with `on-behalf-of` / `in-app-context`. Its password is prompted at save time unless `pool_password` is given. |
| `pool_password` | no | — | Unattended alternative to the prompt. Moved to the credential store at save time, never persisted in `profiles.db`. |

**`[idp]`** — required for every external type. For `ldap`/`ad` it is the
client-credentials source of the `database_access_token` (there is no user
sign-in), so only `provider`, `tenant_id`/`issuer`, `client_id`,
`client_secret` and `db_scope`/`app_scope` apply.

| Key | Required | Default | Description |
|---|---|---|---|
| `provider` | yes | — | `oci` or `entra`; must match `--type` for `oci`/`entra` profiles. |
| `issuer` | `oci` | — | OCI IAM identity domain URL (`https://idcs-<id>.identity.oraclecloud.com`); discovery uses `<issuer>/.well-known/openid-configuration`. |
| `tenant_id` | `entra` | — | Entra directory (tenant) GUID; discovery uses `https://login.microsoftonline.com/<tenant_id>/v2.0/…`. |
| `client_id` | yes | — | Client (application) ID of the app registration / confidential application. |
| `client_secret` | see text | — | Client secret. Needed whenever an application token is obtained (`--grant client-credentials`, `on-behalf-of`, `in-app-context`, `ldap`/`ad`); optional for a public-client `direct-user` login. Moved to the credential store at save time. |
| `db_scope` | yes¹ | — | Scope of the database resource, e.g. `https://<db_host>:1521/ORCLOCIall` (OCI) or `https://<domain>/<db-app-id>/sessions:scope:connect` (Entra). The scope the end user signs in with for `direct-user`, and the target of the OBO exchange. |
| `app_scope` | yes¹ | derived from `db_scope` | The **database resource scope** QuinSQL requests for the application's own token (client-credentials grant, no end user signed in). This token is the session logon for `direct-app`, and for `in-app-context` / `on-behalf-of` without `pool_user`; for `ldap`/`ad` it is the `database_access_token`. It names the same database as `db_scope`. Only the form differs: Entra's client-credentials grant accepts only `<resource>/.default`, so a permission-specific `db_scope` cannot be reused there. **OCI:** optional when `db_scope` is set; unset, it is `db_scope` unchanged (OCI accepts the same scope for both grants). **Entra:** optional when `db_scope` is set; unset, it is `db_scope` with its last path segment replaced by `.default` (`https://<domain>/<db-app-id>/sessions:scope:connect` → `https://<domain>/<db-app-id>/.default`). Set it explicitly only when that default is wrong (e.g. an App ID URI such as `api://<id>/.default`), or on a profile that never signs a user in (`direct-app`, `ldap`/`ad`) and omits `db_scope`. |
| `user_scope` | `on-behalf-of` | — | The application's own sign-in scope for `on-behalf-of` / `in-app-context` (token audience = this client), e.g. `<client-id>/sessions:scope:connect` on Entra. Required for `on-behalf-of`; recommended for `in-app-context` (without it the end-user token carries the database audience — save warns); ignored with a warning for `direct-user` / `direct-app`. Must differ from `db_scope`. |
| `extra_scopes` | no | `["openid"]` (oci), `["openid","profile"]` (entra) | Additional scopes requested with every user sign-in. Setting it replaces the default list. |
| `refresh_tokens` | no | `true` | Request `offline_access` so the IdP issues a refresh token for silent renewal; `false` for app registrations that cannot issue one (every expiry then needs a new sign-in). |
| `callback_host` | no | `localhost` | Host of the auth-code loopback redirect `http://<host>:<port><path>`. |
| `callback_port` | no | `8765` | Port of the loopback redirect. `0` picks a free port — only usable where the IdP accepts any loopback port (Entra); OCI requires the exact registered redirect URI. |
| `callback_path` | no | `/callback` | Path of the loopback redirect. Host, port and path together must match a redirect URI registered on the application. |
| `device_poll_interval_secs` | no | `5` | Device-code polling interval; an `interval` returned by the IdP takes precedence. |
| `login_timeout_secs` | no | `300` | How long a browser (auth-code) or device-code sign-in may take before it is abandoned. |

¹ At least one of `db_scope` / `app_scope` is required; user grants need
`db_scope`.

**`[directory]`** — `ldap`/`ad` only (an error for `oci`/`entra`). Passwords
are never accepted here: the user and service passwords are prompted at
save time and kept in the credential store. Where `ldap` and `ad` differ,
the `ad` default is shown second.

| Key | Required | Default (ldap / ad) | Description |
|---|---|---|---|
| `server` | yes | — | `ldap://` or `ldaps://` URL; port 389 / 636 filled in when omitted. |
| `starttls` | no | `false` | Upgrade an `ldap://` connection with STARTTLS. |
| `tls_ca_file` | no | system roots | PEM file of the CA that signed the directory's certificate. |
| `tls_insecure` | no | `false` | Skip TLS certificate verification (lab use only; warned on every connect). |
| `timeout_secs` | no | `10` | Timeout of each directory operation. |
| `referrals` | no | `false` | Follow LDAP referrals. |
| `bind_mode` | no | `service` | `service`: search the user as `bind_dn`, then bind as the user to verify the password. `user`: bind as the user directly through `user_dn_template`. |
| `bind_dn` | `service` | — | Service-account DN; its password is prompted at save time. |
| `user_dn_template` | `user` | — | DN template for `bind_mode = "user"`, `{user}` replaced by the login, e.g. `uid={user},ou=people,dc=example,dc=com`. |
| `base_dn` | yes | — | Base DN of the directory. |
| `user_base_dn` | no | `base_dn` | Search base for user entries. |
| `user_class` | no | `inetOrgPerson` / `user` | objectClass of user entries. |
| `user_attr` | no | `uid` / `sAMAccountName` | Attribute matched against the login (`--user`). |
| `user_filter` | no | empty | Extra LDAP filter ANDed into the user search. |
| `username_attr` | no | `user_attr` | Attribute whose value is sent as `end_user_name` (must match a `CREATE END USER`). |
| `user_attrs` | no | `[]` | Extra user attributes to read, for `attribute_map` and `/deepsec euc`. |
| `group_base_dn` | no | `base_dn` | Search base for group entries. |
| `group_class` | no | `groupOfNames` / `group` | objectClass of group entries. |
| `group_name_attr` | no | `cn` | Group attribute used as the role name by `group_to_role`. |
| `membership_mode` | no | `both` / `user` | How groups are found: `group` (search groups whose `group_member_attr` lists the user), `user` (read `user_member_attr` on the user entry), `both`. |
| `group_member_attr` | no | `member` | Member attribute of group entries (`member`, `uniqueMember`, `memberUid`). |
| `user_member_attr` | no | `memberOf` | Attribute on the user entry listing its groups. |
| `nested_groups` | no | `false` / `true` | Expand nested groups (AD: `LDAP_MATCHING_RULE_IN_CHAIN`; LDAP: bounded walk). |
| `max_depth` | no | `5` | Depth limit of the nested-group walk. |
| `group_to_role` | no | `{ source = "name", strip_prefix = "", add_prefix = "", case = "upper" }` | Group → data-role name mapping: `source` `name` \| `dn`, prefix stripped / added, `case` `upper` \| `lower` \| `asis`. |
| `role_map` | no | `{}` | Explicit `"<group DN>" = "ROLE"` overrides, matched case-insensitively; win over `group_to_role`. |
| `role_filter` | no | empty (all) | Regex selecting which mapped roles are requested in `data_roles`; the others stay visible in `/deepsec euc`. |
| `send_groups_as_roles` | no | `true` | `false`: groups are shown in `/deepsec euc` / `eval` but not requested as data roles. |
| `attribute_context` | with `attribute_map` | — | END USER CONTEXT (`SCHEMA.CTX`) that receives mapped directory attributes. |
| `attribute_map` | no | `{}` | `<ldap attribute> = "<context attribute>"` copies into `attributes`. |
| `attribute_case` | no | `upper` | Case applied to mapped attribute values: `upper` \| `lower` \| `as-is` (data-grant predicates compare case-sensitively). |

### What connect-save verifies

[^ top](#table-of-contents)

Each check prints `<label>… ok`/`failed`; a failure saves nothing (no
profile row, no credential-store entries, no extracted wallet).

```
TLS <db_host>:2484… ok
Metadata profile SYSTEMpro… ok (Oracle 23.26.4.0.0, DDS dictionary 7 views)
Ldaps://ad2019.contoso.com:636 as asmith… ok      ← ldap/ad only: real bind + user lookup
IdP entra… ok
Pool account DDSLAB_POOL… ok                      ← only when pool_user is set
Profile 'ENTRA-obo' saved to /home/oracle/.quinsql/profiles.db
Secrets were moved to the credential store — you can delete config/entra-id.toml now.
```

In order: TLS server trust → metadata profile connect + DDS dictionary probe
(Oracle ≥ 23.26, the DDS views readable) → directory bind (ldap/ad)
→ IdP discovery → pool-account connect. Common failures: non-TCPS DSN,
`metadata_profile 'X' must exist and be a local profile`,
`invalid directory credentials for <user>`,
`identity provider discovery failed (<url>)`,
`pool account <u>: invalid password`.

### connect-test

[^ top](#table-of-contents)

`quinsql connect-test <profile>` exercises the sign-in without opening a
database session: it runs the OIDC grant (or the directory login for
ldap/ad) and prints the decoded claims. On an on-behalf-of profile it also
performs the OBO exchange and prints two blocks — `Application token
(session logon):` and `On-behalf-of token (database_access_token):`. See
[USERGUIDE-CLI.md](USERGUIDE-CLI.md#connect-test) for flags and output.

### Connect flags: --fresh, --login, --no-browser

[^ top](#table-of-contents)

A cached sign-in is reused while it has at least 15 minutes left
(`Using cached sign-in for alice, expires in Ns`), renewed silently through
the refresh token below that, and only when neither works does a browser or
device code appear. For demonstrating the login itself that is inconvenient —
the three flags exist on `quinsql connect`, `connect-test` and the REPL's
`/connect`:

| Flag | Effect |
|---|---|
| `--fresh` | Ignore the token cache and the refresh token: new sign-in + new app token |
| `--login` | `--fresh` plus `prompt=login`: the IdP asks for credentials even with SSO alive |
| `--no-browser` | Do not open a browser; print the URL / device code only |

```bash
quinsql connect ORCLENTRA-obo --login     # full IdP credential page every time
```

The flags apply to that one sign-in only — a later connect without flags
reuses the cache again. They are ignored with a notice on local profiles
and **rejected** on `ldap`/`ad` profiles
(`--login are only valid for oci/entra profiles ('AD-obo' is type ad)`).

**SSH caveat:** the auth-code grant finishes on the loopback callback
`http://localhost:8765/callback` — over SSH forward the port
(`ssh -L 8765:localhost:8765`) or use a `device-code` profile, which works
anywhere.

### The --dds context file

[^ top](#table-of-contents)

`quinsql connect <profile> --dds f.json` (or `quinsql --dds f.json` before
the picker) merges a JSON document into the fresh end-user context — the
seed values an application would set at startup:

```json
{
  "context":    "DDSLAB.LAB_CTX",
  "attributes": { "network_zone": "CORP", "department": "FINANCE" },
  "data_roles": ["DDSLAB_CATALOG_ROLE"],
  "identity":   { "key": "session-42" }
}
```

`attributes` is a flat object placed under `context` (then required) or an
object of `"SCHEMA.CTX": {…}` blocks for several contexts; `data_roles`
unions with the login result; `identity.key` is the optional two-tuple
context key for ldap/ad. Merge order is login → `--dds` → `/deepsec set`,
each value keeping its provenance (`token`/`directory`/`file`/`user`). On a
local profile the file is ignored with a notice; a malformed file is
rejected before any sign-in.

---

## The End-User Context: /deepsec euc

[^ top](#table-of-contents)

`/deepsec euc` prints the current end-user context as two highlighted JSON
documents — the **end-user context** and the **status**:

```
▸ end-user context
{
  "profile":  { "name": "ENTRA-obo", "type": "entra", "grant": "device-code", "access": "on-behalf-of" },
  "identity": { "kind": "token", "subject": "alice@<my_company>.onmicrosoft.com",
                "name": "alice@<my_company>.onmicrosoft.com",
                "issuer": "https://login.microsoftonline.com/…/v2.0",
                "expires_at": "…", "expires_in": "47m" },
  "data_roles":  ["DDSLAB_SALESREP_ROLE"],
  "attributes":  { "DDSLAB.LAB_CTX": { "network_zone": "CORP", "department": "", "clearance": "" } },
  "claims":      { "access_token": {…}, "id_token": {…}, "app_token": {…} }
}
▸ status
{
  "session":           { "end_user": "alice@…", "account": "DDSLAB_APP", "attached": true },
  "pushed":            { "at": "…", "payload_bytes": 1842, "dirty": false },
  "dirty":             false,
  "asserted_contexts": ["DDSLAB.LAB_CTX"],
  "token_lifetimes":   { "user": "47m", "app": "58m", "user_renewable": true },
  "provenance":        { "data_roles.DDSLAB_SALESREP_ROLE": "token",
                         "attributes.DDSLAB.LAB_CTX.network_zone": "user",
                         "attributes.DDSLAB.LAB_CTX.department": "default" },
  "directory":         null
}
```

What each block means:

- **`profile`/`identity`** — which profile and which end user; `kind` is
  `token` (oci/entra) or `db_user` (ldap/ad two-tuple).
- **`data_roles` / `attributes`** — the effective document the next push
  sends: login result, `--dds` file and your edits merged.
- **`claims`** — decoded claims of every token QuinSQL holds (access, ID,
  app). On an on-behalf-of profile `app_token` is the **OBO** token (what
  the database receives as `database_access_token`) and `logon_token`
  keeps the client-credentials claims (the session logon credential).
  QuinSQL displays them unverified; the database is the verifier.
- **`session`** — `end_user` is what `ORA_END_USER_CONTEXT.username`
  resolved on the server; `account` the DB account the session runs as;
  `attached` is `false` between `/deepsec clear` and the next push;
  `payload_form` reports what a push sends (`single-token` /
  `two-token` / `database-user`).
- **`asserted_contexts` / `token_lifetimes` / `provenance`** — the contexts
  pushed under this token, remaining lifetime per token (`user` is absent
  for directory sessions), and where every value came from
  (`token`/`directory`/`file`/`user`/`default`).

`/deepsec euc --raw` prints the **application document** — what an
application hands the driver, in the wire structure — with tokens redacted
(`"<redacted: 1182 chars, exp 19:02:11>"`), plus a dim footer counting the
schema defaults QuinSQL adds for `unset`/`reset` handling. `--token
access|id|app` prints a raw token once on demand; it is never logged or
written to history.

---

## Changing the Context: set, unset, reset, clear

[^ top](#table-of-contents)

Grammar:

```
/deepsec set   attributes.<SCHEMA>.<CTX>.<name>=<value>
/deepsec set   data_roles+=<ROLE>
/deepsec set   identity.key=<k> | identity.name=<n>      (ldap/ad only)
/deepsec unset attributes.<SCHEMA>.<CTX>.<name>
/deepsec unset data_roles-=<ROLE>
/deepsec reset
/deepsec clear
```

`data_roles` is a set: `+=` adds, `-=` removes by name
(case-insensitive), `set data_roles=[A, B]` replaces. Role names are
upper-cased unless quoted — they are SQL identifiers.

Every change marks the context dirty, rebuilds it and **re-pushes the
complete document** through the normal pipeline (SessionControl policy
gate → driver → audit row), then verifies the push with a round trip; a
rejected push is rolled back to the previous context so the session never
wedges. The database *merges* pushes into a persistent per-token context —
a key left out keeps its old value — which is why `unset` re-asserts the
schema **default** explicitly instead of just omitting the key
(`provenance: default` after the unset). `reset` drops all edits back to
the login baseline + `--dds` and re-pushes; `clear` detaches the context —
before detaching it first delivers the neutral document (schema defaults
for every asserted context), because the database keeps attribute values
for the token's lifetime otherwise. The session continues as the
application identity or pool account (prompt `DDSLAB_APP@ORCLENTRA-obo ▸`)
until the next push re-attaches. `SHOW USER` always reports the identity
the connection was opened as (`USER is "DDSLAB_APP"`, or the pool account),
attached or not — the end user is shown by the prompt and `/deepsec euc`.

**Session end:** QuinSQL releases the context at every clean exit
(`/quit`, `/exit`, Ctrl+D, `EXIT`, `/connect` to another profile, headless
script end): the asserted attributes are reset to their schema defaults
and the requested roles are dropped before the context is detached — the
same neutral-document delivery `clear` performs.

Worked example (the `examples/dds-lab` policies):

```sql
/deepsec set attributes.DDSLAB.LAB_CTX.network_zone=CORP
SELECT COUNT(*) FROM ddslab.customers;      -- 3 → 5 : RESTRICTED rows now pass the predicate
/deepsec unset attributes.DDSLAB.LAB_CTX.network_zone
SELECT COUNT(*) FROM ddslab.customers;      -- back to 3

/deepsec set data_roles+=DDSLAB_CATALOG_ROLE
SELECT COUNT(*) FROM ddslab.products;       -- 0 → 6
/deepsec unset data_roles-=DDSLAB_CATALOG_ROLE
```

Client-side lints read the dictionary through `metadata_profile` and refuse
obvious mistakes before the push:

```
data role DDSLAB_SALESMGR_ROLE is not granted to application identity DDSLAB_APP — requestable: DDSLAB_APP_LOGON_ROLE, DDSLAB_CATALOG_ROLE. IdP-mapped roles come from the token claims only.
attribute "colour" is not defined in END USER CONTEXT DDSLAB.LAB_CTX — valid: clearance, department, limits, max_amount, network_zone
data role DDSLAB_SALESREP_ROLE comes from the token claims (AZURE_ROLE=DeepSec_WEST) and cannot be removed here — it is active for as long as the token carries that claim
refused: signed token claims are read-only
```

---

## Evaluating Effective Access: /deepsec eval

[^ top](#table-of-contents)

`/deepsec eval` reports what the database **really activated** — the roles
of `V$END_USER_DATA_ROLE` — with every reachable object and the grant
behind it (dictionary reads via `metadata_profile`; nothing is simulated):

```
✦ effective access for alice@<my_company>.onmicrosoft.com (user identity)

  session logon
    application token logon (TOKEN_GLOBAL)
    CREATE SESSION      used to connect: data role DDSLAB_APP_LOGON_ROLE → DB role DDSLAB_APP_DB_ROLE
    session privileges  CREATE END USER SECURITY CONTEXT, CREATE SESSION

  active data roles
    DDSLAB_SALESREP_ROLE    user-mapped   AZURE_ROLE=DeepSec_WEST · → DB role DDSLAB_USER_DB_ROLE
                            data grants DDSLAB.SALESREP_CUST_ACCESS, DDSLAB.SALESREP_CUST_FINANCE, DDSLAB.SALESREP_ORD_ACCESS
    DDSLAB_APP_LOGON_ROLE   app-granted   DDSLAB_APP · enabled by default · → DB role DDSLAB_APP_DB_ROLE
                            data grants (none)
    DDSLAB_CATALOG_ROLE     app-granted   DDSLAB_APP · disabled by default · requested (/deepsec set)
                            data grant DDSLAB.CATALOG_PROD_ACCESS

  DDSLAB.CUSTOMERS
    SELECT   rows where region = 'WEST' AND (sensitivity = 'PUBLIC' OR ORA_END_USER_CONTEXT.ddslab.lab_ctx.network_zone = 'CORP')
             ← network_zone = ''
             all columns except DEAL_VALUE
             via data role DDSLAB_SALESREP_ROLE · data grant DDSLAB.SALESREP_CUST_ACCESS
    SELECT   rows where region = 'WEST' AND (…network_zone = 'CORP') AND ORA_END_USER_CONTEXT.ddslab.lab_ctx.department = 'FINANCE'
             ← department = ''
             columns: DEAL_VALUE
             via data role DDSLAB_SALESREP_ROLE · data grant DDSLAB.SALESREP_CUST_FINANCE

  DDSLAB.ORDERS
    SELECT   rows where region = 'WEST' AND (amount <= 5000 OR ORA_END_USER_CONTEXT.ddslab.lab_ctx.clearance = 'L2')
             ← clearance = ''
             all columns
             via data role DDSLAB_SALESREP_ROLE · data grant DDSLAB.SALESREP_ORD_ACCESS

  DDSLAB.PRODUCTS
    SELECT   all rows · all columns
             via data role DDSLAB_CATALOG_ROLE · data grant DDSLAB.CATALOG_PROD_ACCESS

  database roles behind the active data roles
    DDSLAB_APP_DB_ROLE   from DDSLAB_APP_LOGON_ROLE · enabled · used to connect
      system privileges  CREATE END USER SECURITY CONTEXT, CREATE SESSION
      object privileges  (none)
    DDSLAB_USER_DB_ROLE   from DDSLAB_SALESREP_ROLE · enabled
      system privileges  CREATE SESSION
      object privileges  (none)

  4 objects · 4 data grants · 3 active data roles · 2 database roles

  notes
  ⚠ DDSLAB_SALESMGR_ROLE was requested in data_roles but the database did not activate it
    (IdP-mapped to AZURE_ROLE=DeepSec_ALL, which the token does not carry; not granted to application identity DDSLAB_APP)
```

Role origins: `user-mapped <claim>` (an IdP claim the token carries),
`app-granted <identity>` (granted to the application identity, with
`enabled|disabled by default`), `requested (/deepsec set)`,
`granted to END USER <name>` and `directory group <name> · requested`
(directory sessions). The `data grants` continuation line under each
role names the data grants it supplies (`data grants (none)` when it
supplies none). The `← attr = '…'` lines resolve each
`ORA_END_USER_CONTEXT` attribute referenced by a predicate to its current
value — the concrete condition the session will get.

The `session logon` block says how the session was opened (token, pool
password, application vs end-user attach) and, under `used to connect:`,
the `data role → DB role` chain (or the pool account's own grant) whose
`CREATE SESSION` actually opened the session. Roles that only arrived
with the end user's attach are not repeated there; they are listed in
the block below, where `· used to connect` marks the role that logged
on and a pool account shows `pool account · used to connect`.
The `database roles behind the active data roles` block lists the
ordinary roles those links resolve to — their system and object
privileges and whether `SESSION_ROLES` shows them enabled — and adds the
pool account when the profile logs on through one. Object privileges
there are ordinary `DBA_TAB_PRIVS`/`DBA_COL_PRIVS` grants, not data
grants, and are flagged as such in the notes.

Switches: `--verbose` appends the underlying rows as two grids (data
grants, then database-role privileges by path);
`--contexts` lists the END USER CONTEXT definitions (schema default vs
current value); `--explain` asks the configured LLM for a one-shot
plain-language narrative of exactly this output (no tokens, no claims).

Worked diagnosis — a role is active but the object is still `ORA-00942`:
run `/deepsec eval`. If the object's grant line is missing entirely, the
role simply holds no data grant for it — the fix is DDL
(`CREATE DATA GRANT … TO <role>`), not another `set`. The lab's
`CATALOG_PROD_ACCESS` is exactly this case: `DDSLAB_CATALOG_ROLE` can be
active while `ddslab.products` stays invisible until the grant is created.

---

## Directory-Backed End Users (LDAP / AD)

[^ top](#table-of-contents)

For `ldap`/`ad` profiles there is no OIDC user grant. QuinSQL binds to the
directory itself — as the user (`bind_mode = "user"` + `user_dn_template`)
or through a service account (`bind_mode = "service"` + `bind_dn`) —
verifies the password with the bind, reads the entry's attributes and
groups, and pushes a **two-tuple identity**
`{end_user_name, database_access_token}` on the application session. The
directory password is only ever used for the bind — it never reaches
Oracle — and lives in the credential store from `connect-save` on. The
database never calls the directory; it only matches `end_user_name`
against an existing `CREATE END USER <name>`.

Wire shape:

```
--user/password ──► LDAP(S) bind ──► DN, memberOf, attributes
[IDP] client credentials ──► app token
push: { end_user_name="asmith", database_access_token, data_roles[], attributes{} }
```

Groups become data roles through a three-step pipeline:

1. **`group_to_role`** (default) — group name (`cn`/`group_name_attr`),
   optional `strip_prefix`/`add_prefix`, upper-cased.
   `CN=DeepSec_WEST,…` → `DEEPSEC_WEST`.
2. **`role_map`** — explicit `"<group DN>" = "ROLE"` overrides, matched
   case-insensitively; they win over `group_to_role`.
3. **`role_filter`** — a regex selecting which mapped roles are actually
   requested (`role_filter = "^DDSLAB_"` keeps the rest visible in
   `euc.directory.groups` without sending them).

`attribute_map` copies directory attributes into the context's `attributes`
under `attribute_context`; `attribute_case = "upper" | "lower" | "as-is"`
transforms the *values* (predicates compare case-sensitively — AD's
`Finance` becomes `FINANCE` by default). AD additionally resolves the
primary group from `primaryGroupID` (it is not in `memberOf`) and expands
nested groups via `member:1.2.840.113556.1.4.1941:`.

`/deepsec euc` shows the result — identity `kind: "db_user"`, a `directory`
block with the DN, each group with its `source` (`member-of`,
`group-search`, `nested`, `primary`) and mapped `role`, and provenance
`directory`:

```json
"identity": { "kind": "db_user", "name": "asmith", "key": null },
"data_roles": ["DDSLAB_AD_WEST_ROLE"],
"attributes": { "DDSLAB.LAB_CTX": { "department": "FINANCE" } },
"directory": { "dn": "CN=Ana Smith,OU=Employees,DC=contoso,DC=com",
               "username": "asmith",
               "groups": [ { "dn": "CN=DeepSec_WEST,…", "name": "DeepSec_WEST",
                             "source": "member-of", "role": "DDSLAB_AD_WEST_ROLE" } ] }
```

One Oracle-side rule: **only local data roles can be granted to an END
USER** — `GRANT DATA ROLE <idp-mapped role> TO <end user>` fails with
`ORA-52512`; IdP-mapped roles only activate through token group claims.
Roles granted to the END USER activate without any request; directory-group
roles are *requested* and honoured when they are also granted to the
application identity.

---

## Token Lifetime and Renewal

[^ top](#table-of-contents)

- User grants request `offline_access` by default (`[idp] refresh_tokens =
  true`); set it to `false` to live only as long as the access token.
- **15-minute reuse floor:** a cached sign-in/app token is reused only
  while ≥ 15 min remain; below that the user token is silently refreshed
  when a refresh token exists (`Refreshing sign-in…`). The refresh request
  carries the same scopes as the sign-in, so the renewed token is issued for
  the same audience and permission; the next connect reuses it
  (`Using cached sign-in for …`) rather than opening the browser.
- **5-minute renewal before every push:** either token expiring within
  five minutes is renewed before the context goes out — app via client
  credentials, user via its refresh token — and the push output notes it
  (`database-access token renewed (expires in 58m)`,
  `sign-in renewed for alice (expires in 47m)`). On an on-behalf-of
  profile the sign-in is refreshed first and the OBO token is
  re-exchanged: `database-access token (on-behalf-of) renewed
  (expires in Nm)`.
- No refresh token + expired sign-in → the push fails with
  `sign-in expired — run /connect <profile>`; the renewal errors carry the
  same remedy.
- `ORA-46247`, `ORA-52600 (Invalid hash)` and `ORA-52602` on an external
  session get a `hint:` line naming the expired token and the fix
  (`/deepsec reset` renews and re-attaches; `/connect` re-authenticates).
- The status bar counts down whichever token expires first
  (`token ⏱ Nm` / `app ⏱ Nm`, under 15 min); `/deepsec euc` shows
  `token_lifetimes` with per-token `expires_in` — `user` absent for
  directory sessions (they rebind on every connect instead of caching),
  `app` absent for `direct-user` (no application token is held).
- `--login` exists to force the credential page for demos or a different
  account; `/connect <same external profile>` re-authenticates **and**
  carries the current `/deepsec` edits onto the new session — this is also
  how new group membership reaches the session.

---

## Headless Use

[^ top](#table-of-contents)

`quinsql exec` / `file` work on external profiles exactly like local ones —
credentials and tokens come from the credential store / token cache, and by
default no sign-in or DDS lines appear:

```bash
quinsql exec "SELECT COUNT(*) FROM ddslab.customers" -p ENTRA-obo
quinsql exec "SELECT COUNT(*) FROM ddslab.customers" -p ENTRA-obo -v
```

With `-v`/`--verbose` the progress goes to stderr first:
`Using cached sign-in for alice@…, expires in Ns` /
`Directory bind ldaps://ad2019.contoso.com:636 as asmith…` /
`DDS context attached (1 roles, 1 attributes)`. Exit codes are unchanged.
`quinsql job` refuses external profiles:
`external profiles cannot run via "quinsql job" — use "quinsql exec -p <p>"`.

---

## Safety and Audit

[^ top](#table-of-contents)

Every context push is a normal pipeline statement: classified
`SessionControl`, gated by the profile's policy (`confirm` makes each push
ask `[Y/n]`), and written to the audit journal — actor, the typed
`/deepsec …` text, outcome. `/deepsec eval` writes a row naming the
metadata profile used. Raw tokens are never logged, printed by default, or
put in history — `euc --token` output is the deliberate exception, shown
once and not stored. Dictionary reads through `metadata_profile` are
compiled-in, read-only queries with binds; nothing the user typed is ever
executed on the privileged session.

---

## Troubleshooting

[^ top](#table-of-contents)

| Symptom | Likely cause | Fix |
|---|---|---|
| `ORA-01017` / `ORA-01045` at connect | `CREATE SESSION` does not reach the session account (direct-user: data role → DB role chain; app: missing global user or enabled data role → DB role) — or the token was issued for another database (see *Reading the log* below) | Grant the chain the save-time check printed; `connect-save` warns when the metadata profile can verify this |
| `ORA-52602 … Failed to verify claims` on the context push (connect reports `connected as <account> without an end-user security context`) | the `database_access_token` was issued for another database: `[idp] client_id` / `db_scope` belong to a different IAM app or service than the DSN | compare `aud=` in the log with the DSN service; fix `[idp]` and re-run `connect-save` |
| `ORA-52605` on the context push | `CREATE END USER SECURITY CONTEXT` missing for the pool user / app identity's DB role | `GRANT CREATE END USER SECURITY CONTEXT TO <account>` |
| `ORA-52600 … Unauthorized data role` | role requested that is not granted to the application identity | `GRANT DATA ROLE <role> TO <application identity>`; the `set` lint lists what is requestable |
| `ORA-52512` on `GRANT DATA ROLE … TO <end user>` | the role is IdP-mapped — only local data roles reach an END USER by grant | grant a local role, or map the group via `[directory]` |
| `ORA-00942` after a role was requested | no data grant covers the object for any active role | `/deepsec eval` — the object block is absent; add the data grant |
| `ORA-52659` on push | attribute name not in the context's `JSON_SCHEMA` | the `set` lint prints the valid keys |
| `ORA-01031` with attributes set | no data grant on `SYS.END_USER_CONTEXT` for that context | `CREATE DATA GRANT … ON SYS.END_USER_CONTEXT … TO <role>` |
| `ORA-46247` / `Invalid hash` / `ORA-52602` | token expired or context dropped | `hint:` line names the remedy — `/deepsec reset`, else `/connect <profile>` |
| `ORA-52600 … Neither user token nor username provided` on the context push | `obo_form = "single-token"` (default) on a database older than 23.26.4 | apply the 23.26.4 RU, or set `obo_form = "two-token"` |
| `access = "on-behalf-of" is not supported with OCI IAM yet` at `connect-save` | the database does not accept OCI-issued OBO tokens on this release, and QuinSQL has no OCI token-exchange step yet | `access = "in-app-context"` on OCI; OBO is Entra-only for now (directory profiles unaffected) |
| `cached sign-in was issued for a different audience — signing in again` | `access` (or the scope) changed since the last sign-in; the cached token's `scope` does not list the one this profile needs | expected — the new token is issued for `user_scope`. If it appears right after `Refreshing sign-in…` on every renewal, the renewed token came back with another permission; at `level = "debug"` the log shows `refresh-token grant completed scope=…` next to `cached sign-in rejected by audience check … wanted=…` |
| `invalid directory credentials for <user>` | wrong directory password at the bind | re-run `connect-save` with the right password |
| `END USER` unknown / push rejected on ad | `CREATE END USER <name>` missing in the PDB | `CREATE END USER <name>` (see `09_directory_end_user.sql`) |
| `--fresh are only valid for oci/entra profiles` | login flags on an ldap/ad profile | drop the flag — directories rebind anyway |
| `--dds ignored: profile 'x' is a local profile` | `--dds` on a local profile | use an external profile |
| `--dds ignored: a direct-user session is the end user already` | `--dds` with `access = "direct-user"` | the database refuses a security context on an end-user session — expected |
| `/deepsec: profile 'x' is a local profile — no end-user context` | `/deepsec` on a local profile | `/deepsec` exists only on external profiles |
| `TLS … failed` at connect-save | server cert not trusted | `--wallet-path <dir>` with `ewallet.pem`, or add the CA to the OS store |
| `directory connection is not encrypted` warning | plain `ldap://` server | use `ldaps://` or `starttls = true` |
| `TLS verification disabled …` warning | `tls_insecure = true` in `[directory]` | configure `tls_ca_file` instead |

### Reading the log

Every external connect records which token was used for what in the log
file (`[logging] file`, default `~/.quinsql/quinsql.log`) — as a claim
summary (`iss`, `client`, `aud`, `sub`, `exp`), never the token itself or
any personal claim. At the default `level = "warn"` only rejections are
written; `level = "info"` adds the accepted logons and every context push.

A token minted for the wrong database looks like this (`aud` names
`ORCLPDB`, the DSN names `ORCLOCI`):

```
WARN quinsql_core::external: token logon rejected by the database profile=AD-obo dsn=tcps://<db_host>:2484/ORCLOCI subject=Application summary=iss=https://identity.oraclecloud.com/ client=<client_id> aud=https://<db_host>:1521/ORCLPDB sub=<client_id> exp=2026-11-14T01:27:09+00:00 error=ORA-01017: invalid credential or not authorized; logon denied
WARN quinsql_core::external: DDS context rejected by the database profile=AD-obo-pool ora_code=Some(52602) database_access_token=iss=… client=<client_id> aud=https://<db_host>:1521/ORCLPDB sub=<client_id> exp=… end_user_token=- error=ORA-52602: Invalid database access token in the end-user security context: Failed to verify claims
WARN quinsql_core::external: DDS context rejected at connect — session continues without the requested context profile=AD-obo-pool account=DDSLAB_POOL rejected=ORA-52602: …
```

The same wrong token fails as `ORA-01017` when it is the session logon
(no `pool_user`) and as `ORA-52602` when a pool account logs on and the
token is pushed as `database_access_token`. `connect-test` does not catch
this: it mints the token and prints its claims but never presents it to
the database — check `aud` there against the DSN. On a context rejection
the `DDS context rejected by the database` line appears twice: the
requested push, then the rolled-back retry QuinSQL makes before detaching.
Lines are appended; the file is never truncated by QuinSQL.

---

## Related Documents

[^ top](#table-of-contents)

- [USERGUIDE-CLI.md](USERGUIDE-CLI.md) — `connect`, `connect-save`, `connect-test`, headless flags
- [USERGUIDE-TUI.md](USERGUIDE-TUI.md) — `/connect`, `/deepsec` in the REPL
- `IDP-DDS-OCI-TEST.md`, `IDP-DDS-ENTRA-TEST.md`, `IDP-DDS-AD-TEST.md` — the lab walkthroughs every output above comes from (one per identity provider / directory)
- `examples/idp-config/` — profile TOML templates per provider
- `examples/dds-lab/` — the self-contained DDS lab schema
