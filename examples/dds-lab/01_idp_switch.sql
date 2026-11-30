-- 01_idp_switch.sql - point the PDB at ONE identity provider.
-- Run as SYSTEM (DBA role carries ALTER SYSTEM):
--   quinsql file 01_idp_switch.sql lab_env.dbsrv26.sql entra|oci -p <SYSTEM profile>
-- Only the one-time OCI credential (DBMS_CREDENTIAL, see the reminder below)
-- has to be created as SYS; this script never creates it.
-- Sets IDENTITY_PROVIDER_TYPE and the matching config parameter
-- (IDENTITY_PROVIDER_CONFIG for entra, IDENTITY_PROVIDER_OAUTH_CONFIG for oci),
-- then prints the resulting identity_provider% parameters.
-- OCI mode also checks DBA_CREDENTIALS for OCI_IAM_DOMAIN_DB_CRED$ and prints
-- the DBMS_CREDENTIAL template as a reminder if it is missing.
-- Re-runnable.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

@@&1

DECLARE
  l_idp VARCHAR2(10) := LOWER('&2');
BEGIN
  IF l_idp NOT IN ('entra','oci') THEN
    RAISE_APPLICATION_ERROR(-20900,
      'usage: @01_idp_switch.sql <env-file> <entra|oci>  - got "'||'&2'||'"');
  END IF;
END;
/

COLUMN new_type NEW_VALUE new_type NOPRINT
SELECT CASE LOWER('&2') WHEN 'entra' THEN 'AZURE_AD' ELSE 'OCI_IAM' END AS new_type FROM dual;

COLUMN cfg_json NEW_VALUE cfg_json NOPRINT
SELECT CASE LOWER('&2')
        WHEN 'entra' THEN '{"application_id_uri":"&entra_db_app_id_uri","tenant_id":"&entra_tenant_id","app_id":"&entra_db_app_id"}'
        ELSE '{"app_id":"&oci_db_app_id","domain_url":"&oci_domain_url"}'
       END AS cfg_json
  FROM dual;

ALTER SYSTEM SET identity_provider_type = '&new_type' SCOPE=BOTH;

COLUMN cfg_param NEW_VALUE cfg_param NOPRINT
SELECT CASE LOWER('&2') WHEN 'entra' THEN 'identity_provider_config'
                        ELSE 'identity_provider_oauth_config' END AS cfg_param
  FROM dual;

BEGIN
  EXECUTE IMMEDIATE 'ALTER SYSTEM SET '||'&cfg_param'||q'[=']'||'&cfg_json'||q'[']'||' SCOPE=BOTH';
END;
/

-- Resulting parameters: the type, then the config the new type reads,
-- then the other provider's config (kept by Oracle, ignored while inactive).
DECLARE
  PROCEDURE show(p_name IN VARCHAR2, p_note IN VARCHAR2 DEFAULT NULL) IS
    l_v VARCHAR2(4000);
  BEGIN
    SELECT value INTO l_v FROM v$parameter WHERE name = p_name;
    IF l_v IS NULL THEN
      DBMS_OUTPUT.PUT_LINE(p_name||' = <not set>'||p_note);
    ELSIF l_v LIKE '{%' THEN
      DBMS_OUTPUT.PUT_LINE(p_name||' ='||p_note);
      SELECT JSON_SERIALIZE(l_v PRETTY) INTO l_v FROM dual;
      -- one PUT_LINE per JSON line (a multi-line value counts as one line for LINESIZE)
      FOR r IN (SELECT REGEXP_SUBSTR(l_v, '[^'||CHR(10)||']+', 1, LEVEL) AS ln
                  FROM dual
               CONNECT BY REGEXP_SUBSTR(l_v, '[^'||CHR(10)||']+', 1, LEVEL) IS NOT NULL) LOOP
        DBMS_OUTPUT.PUT_LINE('  '||r.ln);
      END LOOP;
    ELSE
      DBMS_OUTPUT.PUT_LINE(p_name||' = '||l_v||p_note);
    END IF;
  END;
BEGIN
  DBMS_OUTPUT.PUT_LINE('--- identity provider parameters after the switch ---');
  show('identity_provider_type');
  IF LOWER('&2') = 'entra' THEN
    show('identity_provider_config', '   (used by AZURE_AD)');
    show('identity_provider_oauth_config', '   (OCI_IAM only - inactive)');
  ELSE
    show('identity_provider_oauth_config', '   (used by OCI_IAM)');
    show('identity_provider_config', '   (AZURE_AD only - inactive)');
  END IF;
END;
/

-- OCI only: the DB-to-IAM credential must exist AND be owned by SYS - the
-- database reads SYS.OCI_IAM_DOMAIN_DB_CRED$; a copy created as SYSTEM (or any
-- other user) is listed in DBA_CREDENTIALS but never used.
-- The username is printed so a credential cloned from another PDB (still
-- holding that PDB's resource-app client id) is visible: it must be the
-- CLIENT id of the resource application whose App ID is in app_id above -
-- fix with DBMS_CREDENTIAL.UPDATE_CREDENTIAL (USERNAME, then PASSWORD) as SYS.
DECLARE
  l_sys    NUMBER := 0;
  l_owners VARCHAR2(4000);
  l_user   VARCHAR2(4000);
BEGIN
  IF LOWER('&2') = 'oci' THEN
    SELECT COUNT(CASE WHEN owner = 'SYS' THEN 1 END),
           LISTAGG(owner, ', ') WITHIN GROUP (ORDER BY owner),
           MAX(CASE WHEN owner = 'SYS' THEN username END)
      INTO l_sys, l_owners, l_user
      FROM dba_credentials
     WHERE credential_name = 'OCI_IAM_DOMAIN_DB_CRED$';
    IF l_sys = 0 THEN
      IF l_owners IS NULL THEN
        DBMS_OUTPUT.PUT_LINE('NOTE: credential OCI_IAM_DOMAIN_DB_CRED$ not found in DBA_CREDENTIALS.');
      ELSE
        DBMS_OUTPUT.PUT_LINE('NOTE: credential OCI_IAM_DOMAIN_DB_CRED$ exists but is owned by '||l_owners||', not SYS - it will not be used.');
      END IF;
      DBMS_OUTPUT.PUT_LINE('      Create it once as SYS (AS SYSDBA, inside this PDB) before OCI token logons, e.g.:');
      DBMS_OUTPUT.PUT_LINE('      BEGIN DBMS_CREDENTIAL.CREATE_CREDENTIAL(');
      DBMS_OUTPUT.PUT_LINE('        credential_name => ''OCI_IAM_DOMAIN_DB_CRED$'',');
      DBMS_OUTPUT.PUT_LINE('        username        => ''<DB resource app CLIENT id - not its App ID>'',');
      DBMS_OUTPUT.PUT_LINE('        password        => ''<DB resource app client secret>''); END; /');
    ELSE
      DBMS_OUTPUT.PUT_LINE('credential SYS.OCI_IAM_DOMAIN_DB_CRED$ present (username = '||l_user||')');
      DBMS_OUTPUT.PUT_LINE('      must be the CLIENT id of the resource application whose App ID is &oci_db_app_id;');
      DBMS_OUTPUT.PUT_LINE('      if not (e.g. PDB cloned from another lab), as SYS: DBMS_CREDENTIAL.UPDATE_CREDENTIAL(''OCI_IAM_DOMAIN_DB_CRED$'', ''USERNAME'', ''<client id>'') and (..., ''PASSWORD'', ''<secret>'')');
    END IF;
  END IF;
END;
/
