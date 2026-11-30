-- lab_env.sql - IdP substitution variables for the dds-lab scripts (§2.1).
-- This is the PUBLISHABLE copy: every value is a <PLACEHOLDER>.
-- The filled-in copy for the lab PDB lives in lab_env.dbsrv26.sql.
-- Each variable is consumed by the numbered scripts via @@<env-file>.

DEFINE entra_tenant_id    = '<AZURE_TENANT_ID>'           -- Entra tenant GUID (identity_provider_config.tenant_id)
DEFINE entra_db_app_id    = '<AZURE_DB_APP_ID>'           -- Entra app registration the DB trusts (identity_provider_config.app_id)
DEFINE entra_db_app_id_uri= '<AZURE_DB_APP_ID_URI>'       -- application_id_uri of that DB app registration
DEFINE entra_client_id    = '<AZURE_CLIENT_APP_ID>'       -- Entra client (QuinSQL) application id - AZURE_CLIENT_ID mappings
DEFINE oci_domain_url     = '<OCI_IAM_DOMAIN_URL>'        -- e.g. https://idcs-xxx.identity.oraclecloud.com:443
DEFINE oci_db_app_id      = '<OCI_DB_APP_ID>'             -- resource application APP ID (not its client id) - app_id in identity_provider_oauth_config
                                                          -- the resource app's CLIENT id + secret go only into SYS.OCI_IAM_DOMAIN_DB_CRED$,
                                                          -- created once per PDB as SYS (OCI-ENTRA-CONFIG-PUBLIC.md step 5); never stored here
DEFINE oci_client_id      = '<OCI_CLIENT_APP_ID>'         -- OCI confidential application id - IAM_OAUTH_CLIENT_ID mappings
DEFINE role_west          = '<IDP_WEST_GROUP>'            -- IdP group/app-role for the sales-rep tier (e.g. DDS_WEST)
DEFINE role_all           = '<IDP_ALL_GROUP>'             -- IdP group/app-role for the sales-manager tier (e.g. DDS_ALL)
