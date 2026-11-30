-- 09_directory_end_user.sql - Phase 8: local END USER for the LDAP / AD
-- scenarios. OPTIONAL: only the AD/LDAP
-- scenarios need it; 08_verify reports it on its own line.
-- Run as SYSTEM:  quinsql file 09_directory_end_user.sql -p <SYSTEM profile>
--
-- The directory (AD ad2019.contoso.com) authenticates the person; QuinSQL
-- then pushes the two-tuple identity { end_user_name = <sAMAccountName>,
-- database_access_token = <app token> } on an application session. The
-- database only has to know the END USER by name (no password: "the
-- application's trust", DDS guide "Local Authentication for
-- Application-Mediated Connections").
--
-- Creates:
--   END USER ASMITH                          (no password; name = AD sAMAccountName)
--   DATA ROLE DDSLAB_AD_EMPLOYEE_ROLE (local, enabled) granted to END USER ASMITH
--        -> the "granted to the END USER" path: active without any request and
--           NOT granted to DDSLAB_APP (the application cannot request it).
--           Only LOCAL data roles can be granted to an END USER: an IdP-mapped
--           role (03's DDSLAB_SALESREP_ROLE, "MAPPED TO ...") is refused with
--           ORA-52512 - it is activated by token group claims only.
--   DATA GRANT DDSLAB.AD_EMP_PROD_ACCESS     products, all columns, all rows
--   DATA ROLE DDSLAB_AD_WEST_ROLE (local, DISABLED) granted to DDSLAB_APP
--        -> the "directory group -> data role" path: [directory] role_map
--           maps CN=DeepSec_WEST to it and QuinSQL REQUESTS it in data_roles;
--           the database honours the request because the application
--           identity holds the role (ungranted requests are silently ignored)
--   DATA GRANT DDSLAB.AD_WEST_CUST_ACCESS   customers WEST, DEAL_VALUE masked,
--                                            RESTRICTED rows need LAB_CTX.network_zone = 'CORP'
--   DATA GRANT DDSLAB.AD_WEST_CUST_FINANCE  customers DEAL_VALUE, same rows,
--                                            needs LAB_CTX.department = 'FINANCE'
--                                            (asmith's AD department is "Finance";
--                                            [directory] attribute_case = "upper" sends FINANCE)
--   DATA GRANT DDSLAB.AD_WEST_CTX_ATTR_ACCESS  SYS.END_USER_CONTEXT row for
--                                            DDSLAB.LAB_CTX to the AD role
-- Needs: 02 (tables), 04 (DDSLAB_APP), 06 (LAB_CTX).
-- Re-runnable: END USER IF NOT EXISTS; both AD roles are dropped and
-- re-created (OR REPLACE is refused once a role is granted, ORA-52539) and
-- their grants re-created right after.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

-- prerequisites
DECLARE
  l_n NUMBER;
BEGIN
  SELECT COUNT(*) INTO l_n FROM dba_application_identities WHERE application_name = 'DDSLAB_APP';
  IF l_n = 0 THEN
    RAISE_APPLICATION_ERROR(-20901, 'DDSLAB_APP missing - run 04_application_identity.sql first');
  END IF;
  SELECT COUNT(*) INTO l_n FROM dba_tables WHERE owner = 'DDSLAB' AND table_name = 'PRODUCTS';
  IF l_n = 0 THEN
    RAISE_APPLICATION_ERROR(-20902, 'DDSLAB.PRODUCTS missing - run 02_schema_data.sql first');
  END IF;
  SELECT COUNT(*) INTO l_n FROM dba_end_user_context_definitions
   WHERE context_owner = 'DDSLAB' AND context_name = 'LAB_CTX';
  IF l_n = 0 THEN
    RAISE_APPLICATION_ERROR(-20903, 'DDSLAB.LAB_CTX missing - run 06_end_user_context.sql first');
  END IF;
END;
/

-- 1. the local end user (name = the directory login, sAMAccountName)
CREATE END USER IF NOT EXISTS asmith;
EXEC DBMS_OUTPUT.PUT_LINE('created END USER ASMITH (no password - authenticated by the directory, attached by the application)');

-- 2. end-user-granted path: a local role active for asmith without any
--    request (not granted to DDSLAB_APP). IdP-mapped roles cannot be granted
--    to an END USER (ORA-52512).
DROP DATA ROLE IF EXISTS ddslab_ad_employee_role;
CREATE DATA ROLE ddslab_ad_employee_role;
GRANT DATA ROLE ddslab_ad_employee_role TO asmith;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA ROLE DDSLAB_AD_EMPLOYEE_ROLE (local) and granted it to END USER ASMITH - active without any request');

CREATE OR REPLACE DATA GRANT ddslab.ad_emp_prod_access
AS SELECT ON ddslab.products
TO ddslab_ad_employee_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.AD_EMP_PROD_ACCESS: products, all rows -> DDSLAB_AD_EMPLOYEE_ROLE');

-- 3. directory-group path: a local DISABLED role the application may request
DROP DATA ROLE IF EXISTS ddslab_ad_west_role;
CREATE DATA ROLE ddslab_ad_west_role DISABLED;
GRANT DATA ROLE ddslab_ad_west_role TO ddslab_app;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA ROLE DDSLAB_AD_WEST_ROLE (local, DISABLED) and granted it to DDSLAB_APP - requested via [directory] role_map CN=DeepSec_WEST');

CREATE OR REPLACE DATA GRANT ddslab.ad_west_cust_access
AS SELECT (ALL COLUMNS EXCEPT deal_value) ON ddslab.customers
WHERE region = 'WEST'
  AND (sensitivity = 'PUBLIC' OR ORA_END_USER_CONTEXT.ddslab.lab_ctx.network_zone = 'CORP')
TO ddslab_ad_west_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.AD_WEST_CUST_ACCESS: customers WEST, DEAL_VALUE masked, RESTRICTED needs LAB_CTX.network_zone=CORP -> DDSLAB_AD_WEST_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.ad_west_cust_finance
AS SELECT (deal_value) ON ddslab.customers
WHERE region = 'WEST'
  AND (sensitivity = 'PUBLIC' OR ORA_END_USER_CONTEXT.ddslab.lab_ctx.network_zone = 'CORP')
  AND ORA_END_USER_CONTEXT.ddslab.lab_ctx.department = 'FINANCE'
TO ddslab_ad_west_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.AD_WEST_CUST_FINANCE: customers DEAL_VALUE, same rows, needs LAB_CTX.department=FINANCE (AD department, upper-cased) -> DDSLAB_AD_WEST_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.ad_west_ctx_attr_access
AS SELECT ON SYS.END_USER_CONTEXT
WHERE OWNER = 'DDSLAB' AND NAME = 'LAB_CTX'
TO ddslab_ad_west_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.AD_WEST_CTX_ATTR_ACCESS on SYS.END_USER_CONTEXT (OWNER=DDSLAB, NAME=LAB_CTX) -> DDSLAB_AD_WEST_ROLE');
