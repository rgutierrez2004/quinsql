-- 03_direct_user_logon.sql - P1: end-user direct logon.
-- Run as SYSTEM:
--   quinsql file 03_direct_user_logon.sql lab_env.dbsrv26.sql entra|oci -p <SYSTEM profile>
-- Creates: data role DDSLAB_SALESREP_ROLE  mapped to the IdP group &&role_west
--          data role DDSLAB_SALESMGR_ROLE  mapped to the IdP group &&role_all
--          DB role  DDSLAB_USER_DB_ROLE    with CREATE SESSION, granted to both
--          data roles (without it the direct logon fails with ORA-01017).
-- Re-runnable: data roles are OR REPLACE'd, the DB role is dropped and re-created.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

@@&1

DECLARE
  l_idp VARCHAR2(10) := LOWER('&2');
BEGIN
  IF l_idp NOT IN ('entra','oci') THEN
    RAISE_APPLICATION_ERROR(-20900,
      'usage: @03_direct_user_logon.sql <env-file> <entra|oci>  - got "'||'&2'||'"');
  END IF;
END;
/

COLUMN rep_map NEW_VALUE rep_map NOPRINT
SELECT CASE LOWER('&2') WHEN 'entra' THEN 'AZURE_ROLE='      ELSE 'IAM_OAUTH_GROUP=' END
        || '&&role_west' AS rep_map FROM dual;

COLUMN mgr_map NEW_VALUE mgr_map NOPRINT
SELECT CASE LOWER('&2') WHEN 'entra' THEN 'AZURE_ROLE='      ELSE 'IAM_OAUTH_GROUP=' END
        || '&&role_all'  AS mgr_map FROM dual;

CREATE OR REPLACE DATA ROLE ddslab_salesrep_role MAPPED TO '&rep_map';
EXEC DBMS_OUTPUT.PUT_LINE('created DATA ROLE DDSLAB_SALESREP_ROLE MAPPED TO '''||'&rep_map'||'''');

CREATE OR REPLACE DATA ROLE ddslab_salesmgr_role MAPPED TO '&mgr_map';
EXEC DBMS_OUTPUT.PUT_LINE('created DATA ROLE DDSLAB_SALESMGR_ROLE MAPPED TO '''||'&mgr_map'||'''');

BEGIN
  EXECUTE IMMEDIATE 'DROP ROLE ddslab_user_db_role';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE <> -1919 THEN RAISE; END IF;  -- ORA-01919 role does not exist
END;
/
CREATE ROLE ddslab_user_db_role;
GRANT CREATE SESSION TO ddslab_user_db_role;
EXEC DBMS_OUTPUT.PUT_LINE('created ROLE DDSLAB_USER_DB_ROLE with CREATE SESSION');

GRANT ddslab_user_db_role TO ddslab_salesrep_role;
GRANT ddslab_user_db_role TO ddslab_salesmgr_role;
EXEC DBMS_OUTPUT.PUT_LINE('granted DDSLAB_USER_DB_ROLE to DDSLAB_SALESREP_ROLE and DDSLAB_SALESMGR_ROLE');
