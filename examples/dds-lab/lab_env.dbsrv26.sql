-- lab_env.dbsrv26.sql - IdP values for the dbsrv26 lab PDBs.
-- Identifiers only - no secrets. Consumed via @@lab_env.dbsrv26.sql.
-- One file for both providers: the scripts read the entra_* or oci_* set
-- according to their <entra|oci> argument; the PDB is chosen by the profile:
--   OCI   lab -> ORCLOCI   (-p ORCLOCI-system,   scripts run with `oci`)
--   Entra lab -> ORCLENTRA (-p ORCLENTRA-system, scripts run with `entra`)
-- IAM registrations: OCI-ENTRA-CONFIG-PUBLIC.md (OCIDB_Resource / OCIWEB_App,
-- ENTRADB_Resource / ENTRAWEB_App).

DEFINE entra_tenant_id    = '<tenant-id>'
DEFINE entra_db_app_id    = '<db-app-d>'
DEFINE entra_db_app_id_uri= 'https://<company>.onmicrosoft.com/<db-app-id>'
DEFINE entra_client_id    = '<client-id>'
DEFINE oci_domain_url     = 'https://idcs-<domain>.identity.oraclecloud.com:443'
DEFINE oci_db_app_id      = '<db-app-id>'
DEFINE oci_client_id      = '<client-id>'
DEFINE role_west          = 'DDS_WEST'
DEFINE role_all           = 'DDS_ALL'
