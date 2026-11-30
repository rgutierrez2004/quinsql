-- 04_application_identity.sql - P2 + P5: application identity.
-- Run as SYSTEM:
--   quinsql file 04_application_identity.sql lab_env.dbsrv26.sql entra|oci -p <SYSTEM profile>
-- Creates: APPLICATION IDENTITY DDSLAB_APP mapped to the client id (P2, form c)
--          DB role DDSLAB_APP_DB_ROLE with CREATE SESSION +
--            CREATE END USER SECURITY CONTEXT
--          data role DDSLAB_APP_LOGON_ROLE (local, ENABLED by default)
--          data role DDSLAB_CATALOG_ROLE   (local, DISABLED by default)  (P5)
--          GRANT DATA ROLE <both> TO DDSLAB_APP
-- NOTE: if ANOTHER application identity is already mapped to the same client
-- id (e.g. an ADV6_ object from another lab), creation fails - run
-- 00_remove_other_labs.sql first. This script detects that case, says so, and
-- exits with failure.
-- Re-runnable (application identity OR REPLACE'd; data roles dropped and re-created).
-- Dropping DDSLAB_CATALOG_ROLE also drops the data grant 07 attaches to it
-- (DDSLAB.CATALOG_PROD_ACCESS), and dropping DDSLAB_APP_LOGON_ROLE takes it
-- out of the attribute grant 06 creates (DDSLAB.LAB_CTX_ATTR_ACCESS), so this
-- script re-creates both grants at the end whenever their objects already
-- exist - a rerun of 04 alone (IdP switch, scenario C restore) leaves the lab
-- complete. Keep them in sync with 06 and 07.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

@@&1

DECLARE
  l_idp VARCHAR2(10) := LOWER('&2');
BEGIN
  IF l_idp NOT IN ('entra','oci') THEN
    RAISE_APPLICATION_ERROR(-20900,
      'usage: @04_application_identity.sql <env-file> <entra|oci>  - got "'||'&2'||'"');
  END IF;
END;
/

COLUMN app_map NEW_VALUE app_map NOPRINT
SELECT CASE LOWER('&2') WHEN 'entra' THEN 'AZURE_CLIENT_ID='      || '&&entra_client_id'
                        ELSE 'IAM_OAUTH_CLIENT_ID=' || '&&oci_client_id' END AS app_map
  FROM dual;

-- Pre-flight: is the mapping string already owned by another identity?
DECLARE
  l_other VARCHAR2(128);
BEGIN
  SELECT application_name INTO l_other
    FROM dba_application_identities
   WHERE UPPER(mapped_to) = UPPER('&app_map')
     AND application_name <> 'DDSLAB_APP'
   FETCH FIRST 1 ROWS ONLY;
  DBMS_OUTPUT.PUT_LINE('ERROR: application identity '||l_other||
    ' is already MAPPED TO '''||'&app_map'||''' -');
  DBMS_OUTPUT.PUT_LINE('       run @00_remove_other_labs.sql to remove the other lab''s objects first.');
  RAISE_APPLICATION_ERROR(-20901,
    'duplicate IdP mapping owned by '||l_other||' - run 00_remove_other_labs.sql first');
EXCEPTION
  WHEN NO_DATA_FOUND THEN NULL;
END;
/

CREATE OR REPLACE APPLICATION IDENTITY ddslab_app MAPPED TO '&app_map';
EXEC DBMS_OUTPUT.PUT_LINE('created APPLICATION IDENTITY DDSLAB_APP MAPPED TO '''||'&app_map'||'''');

BEGIN
  EXECUTE IMMEDIATE 'DROP ROLE ddslab_app_db_role';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE <> -1919 THEN RAISE; END IF;  -- ORA-01919 role does not exist
END;
/
CREATE ROLE ddslab_app_db_role;
GRANT CREATE SESSION TO ddslab_app_db_role;
GRANT CREATE END USER SECURITY CONTEXT TO ddslab_app_db_role;
EXEC DBMS_OUTPUT.PUT_LINE('created ROLE DDSLAB_APP_DB_ROLE with CREATE SESSION, CREATE END USER SECURITY CONTEXT');

-- local data roles: OR REPLACE is rejected (ORA-52539) once the role is granted
-- to an application identity, so drop + create.
DROP DATA ROLE IF EXISTS ddslab_app_logon_role;
DROP DATA ROLE IF EXISTS ddslab_catalog_role;
CREATE DATA ROLE ddslab_app_logon_role ENABLED;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA ROLE DDSLAB_APP_LOGON_ROLE (local, ENABLED by default)');

CREATE DATA ROLE ddslab_catalog_role DISABLED;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA ROLE DDSLAB_CATALOG_ROLE (local, DISABLED by default)');

GRANT ddslab_app_db_role TO ddslab_app_logon_role;
EXEC DBMS_OUTPUT.PUT_LINE('granted DDSLAB_APP_DB_ROLE to DATA ROLE DDSLAB_APP_LOGON_ROLE');

GRANT DATA ROLE ddslab_app_logon_role TO ddslab_app;
GRANT DATA ROLE ddslab_catalog_role TO ddslab_app;
EXEC DBMS_OUTPUT.PUT_LINE('granted DATA ROLES DDSLAB_APP_LOGON_ROLE + DDSLAB_CATALOG_ROLE to DDSLAB_APP');

-- The DROP DATA ROLE above took DDSLAB.CATALOG_PROD_ACCESS (07) with it.
-- Re-create it when the table exists (same statement as 07); on a first
-- build 02 has run but 07 has not yet, and 07 will create it later.
DECLARE
  l_n NUMBER := 0;
BEGIN
  SELECT COUNT(*) INTO l_n FROM dba_tables WHERE owner = 'DDSLAB' AND table_name = 'PRODUCTS';
  IF l_n = 1 THEN
    EXECUTE IMMEDIATE 'CREATE OR REPLACE DATA GRANT ddslab.catalog_prod_access AS SELECT ON ddslab.products TO ddslab_catalog_role';
    DBMS_OUTPUT.PUT_LINE('re-created DATA GRANT DDSLAB.CATALOG_PROD_ACCESS: products -> DDSLAB_CATALOG_ROLE (dropped with the role; same as 07)');
  ELSE
    DBMS_OUTPUT.PUT_LINE('DDSLAB.PRODUCTS not present yet - 07_policies.sql will create DDSLAB.CATALOG_PROD_ACCESS');
  END IF;
END;
/

-- The DROP DATA ROLE of DDSLAB_APP_LOGON_ROLE also removed it from
-- DDSLAB.LAB_CTX_ATTR_ACCESS (06). Re-create that grant with its full grantee
-- list when the END USER CONTEXT exists (same statement as 06); on a first
-- build 06 has not run yet and creates it later.
DECLARE
  l_n NUMBER := 0;
BEGIN
  SELECT COUNT(*) INTO l_n FROM dba_end_user_context_definitions
   WHERE context_owner = 'DDSLAB' AND context_name = 'LAB_CTX';
  IF l_n = 1 THEN
    EXECUTE IMMEDIATE 'CREATE OR REPLACE DATA GRANT ddslab.lab_ctx_attr_access AS SELECT ON SYS.END_USER_CONTEXT WHERE OWNER = ''DDSLAB'' AND NAME = ''LAB_CTX'' TO ddslab_salesrep_role, ddslab_salesmgr_role, ddslab_app_logon_role';
    DBMS_OUTPUT.PUT_LINE('re-created DATA GRANT DDSLAB.LAB_CTX_ATTR_ACCESS: LAB_CTX attributes -> SALESREP, SALESMGR, APP_LOGON roles (logon role dropped above; same as 06)');
    -- APP_PROD_BUDGET (07) hangs off the logon role too and references the
    -- context in its predicate: needs both LAB_CTX and PRODUCTS.
    SELECT COUNT(*) INTO l_n FROM dba_tables WHERE owner = 'DDSLAB' AND table_name = 'PRODUCTS';
    IF l_n = 1 THEN
      EXECUTE IMMEDIATE 'CREATE OR REPLACE DATA GRANT ddslab.app_prod_budget AS SELECT ON ddslab.products WHERE list_price <= ORA_END_USER_CONTEXT.ddslab.lab_ctx.max_amount TO ddslab_app_logon_role';
      DBMS_OUTPUT.PUT_LINE('re-created DATA GRANT DDSLAB.APP_PROD_BUDGET: products with list_price <= LAB_CTX.max_amount -> DDSLAB_APP_LOGON_ROLE (dropped with the role; same as 07)');
    ELSE
      DBMS_OUTPUT.PUT_LINE('DDSLAB.PRODUCTS not present yet - 07_policies.sql will create DDSLAB.APP_PROD_BUDGET');
    END IF;
  ELSE
    DBMS_OUTPUT.PUT_LINE('DDSLAB.LAB_CTX not present yet - 06_end_user_context.sql will create DDSLAB.LAB_CTX_ATTR_ACCESS, 07_policies.sql DDSLAB.APP_PROD_BUDGET');
  END IF;
END;
/
