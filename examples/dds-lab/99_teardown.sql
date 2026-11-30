-- 99_teardown.sql - remove everything 02–07 and 09 created.
-- Run as SYSTEM:  quinsql file 99_teardown.sql -p <SYSTEM profile>
-- Drops: data grants DDSLAB.*, END USER CONTEXT DDSLAB.LAB_CTX, application
--        identity DDSLAB_APP, data roles DDSLAB_*, END USER ASMITH, DB roles
--        DDSLAB_*_DB_ROLE, users DDSLAB_APP_USER, DDSLAB_POOL, DDSLAB (CASCADE).
-- Leaves: IDENTITY_PROVIDER_* parameters untouched.
-- Re-runnable (IF EXISTS on DDS objects; tolerated ORA codes elsewhere).

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR CONTINUE

-- 1. data grants + 2. end user context - only while schema DDSLAB exists
--    (otherwise the DROP itself fails with ORA-52553, owner invalid)
DECLARE
  l_n NUMBER;
  PROCEDURE run_ddl(ddl IN VARCHAR2) IS
  BEGIN
    EXECUTE IMMEDIATE ddl;
  EXCEPTION WHEN OTHERS THEN
    DBMS_OUTPUT.PUT_LINE('drop: '||SQLERRM);
  END;
BEGIN
  SELECT COUNT(*) INTO l_n FROM dba_users WHERE username = 'DDSLAB';
  IF l_n > 0 THEN
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.lab_ctx_attr_access');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.salesrep_cust_access');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.salesrep_ord_access');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.salesmgr_cust_access');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.salesmgr_ord_access');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.catalog_prod_access');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.salesrep_cust_finance');
    -- 09 (optional AD/LDAP objects)
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.ad_west_cust_access');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.ad_west_cust_finance');
    run_ddl('DROP DATA GRANT IF EXISTS ddslab.ad_west_ctx_attr_access');
    run_ddl('DROP END USER CONTEXT IF EXISTS ddslab.lab_ctx');
    DBMS_OUTPUT.PUT_LINE('dropped DATA GRANTS under DDSLAB + END USER CONTEXT DDSLAB.LAB_CTX');
  ELSE
    DBMS_OUTPUT.PUT_LINE('schema DDSLAB absent - no data grants / context to drop');
  END IF;
END;
/

-- 3. application identity
DROP APPLICATION IDENTITY IF EXISTS ddslab_app;
EXEC DBMS_OUTPUT.PUT_LINE('dropped APPLICATION IDENTITY DDSLAB_APP');

-- 4. data roles
DROP DATA ROLE IF EXISTS ddslab_salesrep_role;
DROP DATA ROLE IF EXISTS ddslab_salesmgr_role;
DROP DATA ROLE IF EXISTS ddslab_app_logon_role;
DROP DATA ROLE IF EXISTS ddslab_catalog_role;
DROP DATA ROLE IF EXISTS ddslab_ad_west_role;
DROP DATA ROLE IF EXISTS ddslab_ad_employee_role;
EXEC DBMS_OUTPUT.PUT_LINE('dropped DATA ROLES DDSLAB_*');

-- 4b. local end user of 09 (AD/LDAP scenarios)
DROP END USER IF EXISTS asmith;
EXEC DBMS_OUTPUT.PUT_LINE('dropped END USER ASMITH');

-- 5. DB roles (no IF EXISTS on DROP ROLE - tolerate ORA-01919)
BEGIN
  BEGIN
    EXECUTE IMMEDIATE 'DROP ROLE ddslab_user_db_role';
  EXCEPTION WHEN OTHERS THEN
    IF SQLCODE <> -1919 THEN DBMS_OUTPUT.PUT_LINE('role drop: '||SQLERRM); END IF;
  END;
  BEGIN
    EXECUTE IMMEDIATE 'DROP ROLE ddslab_app_db_role';
  EXCEPTION WHEN OTHERS THEN
    IF SQLCODE <> -1919 THEN DBMS_OUTPUT.PUT_LINE('role drop: '||SQLERRM); END IF;
  END;
END;
/
EXEC DBMS_OUTPUT.PUT_LINE('dropped ROLES DDSLAB_USER_DB_ROLE / DDSLAB_APP_DB_ROLE');

-- 6. users / schemas (no IF EXISTS on DROP USER - tolerate ORA-01918)
BEGIN
  EXECUTE IMMEDIATE 'DROP USER ddslab_app_user CASCADE';
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE = -1940 THEN
    DBMS_OUTPUT.PUT_LINE('ORA-01940: DDSLAB_APP_USER connected - close the QuinSQL session first');
  ELSIF SQLCODE <> -1918 THEN DBMS_OUTPUT.PUT_LINE('app_user drop: '||SQLERRM); END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE 'DROP USER ddslab_pool CASCADE';
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE <> -1918 THEN DBMS_OUTPUT.PUT_LINE('pool drop: '||SQLERRM); END IF;
END;
/
BEGIN
  EXECUTE IMMEDIATE 'DROP USER ddslab CASCADE';
EXCEPTION WHEN OTHERS THEN
  IF SQLCODE <> -1918 THEN DBMS_OUTPUT.PUT_LINE('ddslab drop: '||SQLERRM); END IF;
END;
/
EXEC DBMS_OUTPUT.PUT_LINE('dropped USERS DDSLAB_APP_USER / DDSLAB_POOL / DDSLAB');

EXEC DBMS_OUTPUT.PUT_LINE('=== dds-lab teardown complete (IDENTITY_PROVIDER_* parameters left as-is) ===');
WHENEVER SQLERROR EXIT FAILURE
