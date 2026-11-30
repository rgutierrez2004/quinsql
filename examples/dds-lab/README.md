# dds-lab - self-contained DDS test lab for QuinSQL

Spec, scenarios and expected output: `DDS-OCI-TEST-PUBLIC.md` (PDB `ORCLOCI`), `IDP-DDS-ENTRA-TEST-PUBLIC.md` (PDB `ORCLENTRA`), `IDP-DDS-AD-TEST-PUBLIC.md` (directory scenarios, on `ORCLOCI`).

- Run every script with `quinsql file <script> [args] -p <SYSTEM profile>` of the PDB for that provider: `-p ORCLOCI-system` with `oci`, `-p ORCLENTRA-system` with `entra` (one PDB per IdP - `IDENTITY_PROVIDER_TYPE` is PDB-wide). Scripts are re-runnable and print what they did.
- **Start with `quinsql file 08_verify.sql -p ORCLOCI-system`** (no arguments). It prints the identity provider the PDB is bound to, whether the lab schema/data and objects exist (and for which IdP they were built), which token logon form is active (b or c), whether other labs are present, and the next step. Do what `Next step` says.
- `lab_env.dbsrv26.sql` holds this lab's IdP identifiers for both providers (no secrets); `lab_env.sql` is the publishable placeholder copy. Scripts that need it take it as argument 1 and read the `oci_*` or `entra_*` set according to argument 2.
- Build order: `01 <env> entra|oci` -> `02` -> `03 <env> entra|oci` -> `04 <env> entra|oci` -> `05` (prompts for the pool password) -> `06` -> `07` -> `08`.
- Switch IdP within one PDB (not needed with one PDB per provider): `01`, `03`, `04` with the other provider, then `08`. `02`, `05`, `06`, `07` are provider-neutral.
- `05b <env> create|drop` (Entra only) enables / removes option b (`DDSLAB_APP_USER`), which shadows the application identity while it exists.
- `00_remove_other_labs.sql` is destructive and interactive (type `DROP`) - only when `08` says `Other labs : ... present`.
- `99_teardown.sql` drops everything `02`-`07` created; IdP parameters are left untouched.
- The scripts are plain SQL\*Plus and also run under `sqlplus system/<pw>@ORCLOCI @<script> <args>` - use that only to cross-check a suspected QuinSQL bug.
