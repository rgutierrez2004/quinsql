-- 08_verify.sql - what state is the DDS lab in?
-- Run as SYSTEM, no arguments:
--   quinsql file 08_verify.sql -p <SYSTEM profile>
-- Read-only. Prints seven lines: identity provider, lab schema+data, lab
-- objects (and which IdP they were built for), token logon form, directory
-- end user (09, optional), other labs, and the next step.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

DECLARE
  l_type     VARCHAR2(30);          -- IDENTITY_PROVIDER_TYPE
  l_idp      VARCHAR2(10);          -- ENTRA | OCI | NONE
  l_built    VARCHAR2(10);          -- provider the lab mappings use: ENTRA | OCI | MIXED | NONE
  l_schema   NUMBER := 0;
  l_cust     NUMBER := 0; l_ord NUMBER := 0; l_prod NUMBER := 0;
  l_roles    NUMBER := 0;           -- DDSLAB_* data roles (expect 4)
  l_app      NUMBER := 0;           -- application identity DDSLAB_APP
  l_pool     NUMBER := 0;           -- DDSLAB_POOL
  l_ctx      NUMBER := 0;           -- DDSLAB.LAB_CTX
  l_grants   NUMBER := 0;           -- non-AD data grants owned by DDSLAB (expect 10)
  l_present  VARCHAR2(4000) := ','; -- ',NAME,NAME,' of the grants found
  l_missing  VARCHAR2(4000);        -- expected data grants that are absent
  l_dir_user NUMBER := 0;           -- END USER ASMITH (09, optional)
  l_dir_role NUMBER := 0;           -- DDSLAB_AD_WEST_ROLE + DDSLAB_AD_EMPLOYEE_ROLE (09, expect 2)
  l_dir_grants NUMBER := 0;         -- AD_* data grants (09, expect 4)
  l_optb     NUMBER := 0;           -- DDSLAB_APP_USER (option b)
  l_other    VARCHAR2(4000);        -- other labs' object names
  l_azure    NUMBER := 0; l_iam NUMBER := 0;
  l_objects  VARCHAR2(200);
  l_next     VARCHAR2(400);
  l_lower    VARCHAR2(10);

  PROCEDURE line(k IN VARCHAR2, v IN VARCHAR2) IS
  BEGIN DBMS_OUTPUT.PUT_LINE(RPAD(k, 19)||': '||v); END;
BEGIN
  -- 1. identity provider the PDB is bound to
  BEGIN
    SELECT UPPER(value) INTO l_type FROM v$parameter WHERE name = 'identity_provider_type';
  EXCEPTION WHEN NO_DATA_FOUND THEN l_type := NULL; END;
  l_idp := CASE l_type WHEN 'AZURE_AD' THEN 'ENTRA' WHEN 'OCI_IAM' THEN 'OCI' ELSE 'NONE' END;
  line('Identity provider', l_idp||'  (IDENTITY_PROVIDER_TYPE = '||NVL(l_type,'<not set>')||')');

  -- 2. lab schema + data
  SELECT COUNT(*) INTO l_schema FROM dba_users WHERE username = 'DDSLAB';
  IF l_schema = 1 THEN
    BEGIN EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM ddslab.customers' INTO l_cust; EXCEPTION WHEN OTHERS THEN l_cust := -1; END;
    BEGIN EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM ddslab.orders'    INTO l_ord;  EXCEPTION WHEN OTHERS THEN l_ord  := -1; END;
    BEGIN EXECUTE IMMEDIATE 'SELECT COUNT(*) FROM ddslab.products'  INTO l_prod; EXCEPTION WHEN OTHERS THEN l_prod := -1; END;
    IF l_cust = 12 AND l_ord = 20 AND l_prod = 6 THEN
      line('Lab schema + data', 'present  (DDSLAB: 12 customers, 20 orders, 6 products)');
    ELSE
      line('Lab schema + data', 'present but data differs ('||l_cust||' customers, '||l_ord||
           ' orders, '||l_prod||' products) -> run 02_schema.sql to reseed');
    END IF;
  ELSE
    line('Lab schema + data', 'missing -> run 02_schema.sql');
  END IF;

  -- 3. lab objects and the provider they were built for
  SELECT COUNT(*),
         SUM(CASE WHEN UPPER(mapped_to) LIKE 'AZURE_%' THEN 1 ELSE 0 END),
         SUM(CASE WHEN UPPER(mapped_to) LIKE 'IAM_OAUTH_%' THEN 1 ELSE 0 END)
    INTO l_roles, l_azure, l_iam
    FROM dba_data_roles WHERE data_role LIKE 'DDSLAB%' AND data_role NOT LIKE 'DDSLAB_AD_%';
  SELECT COUNT(*),
         l_azure + SUM(CASE WHEN UPPER(mapped_to) LIKE 'AZURE_%' THEN 1 ELSE 0 END),
         l_iam   + SUM(CASE WHEN UPPER(mapped_to) LIKE 'IAM_OAUTH_%' THEN 1 ELSE 0 END)
    INTO l_app, l_azure, l_iam
    FROM dba_application_identities WHERE application_name = 'DDSLAB_APP';
  SELECT COUNT(*) INTO l_pool FROM dba_users WHERE username = 'DDSLAB_POOL';
  SELECT COUNT(*) INTO l_ctx  FROM dba_end_user_context_definitions
   WHERE context_owner = 'DDSLAB' AND context_name = 'LAB_CTX';
  -- DBA_DATA_GRANTS costs ~0.3 s per evaluation on 26ai and has one row per
  -- grantee: read the lab's distinct grant names ONCE and derive the two
  -- counts and the missing list in PL/SQL. (A MINUS against the view
  -- re-evaluated it per expected name - 14 s.)
  FOR r IN (SELECT DISTINCT grant_name FROM dba_data_grants WHERE owner = 'DDSLAB') LOOP
    IF r.grant_name LIKE 'AD\_%' ESCAPE '\' THEN
      l_dir_grants := l_dir_grants + 1;
    ELSE
      l_grants := l_grants + 1;
    END IF;
    l_present := l_present || ',' || r.grant_name;
  END LOOP;
  l_present := l_present || ',';
  -- which of the 10 grants (06 + 07) are absent
  FOR r IN (SELECT COLUMN_VALUE AS g FROM TABLE(SYS.ODCIVARCHAR2LIST(
              'LAB_CTX_ATTR_ACCESS', 'SALESREP_CUST_ACCESS', 'SALESREP_CUST_FINANCE', 'SALESREP_ORD_ACCESS',
              'SALESREP_ORD_LIMIT', 'SALESREP_CUST_LIMITS',
              'SALESMGR_CUST_ACCESS', 'SALESMGR_ORD_ACCESS', 'CATALOG_PROD_ACCESS', 'APP_PROD_BUDGET'))
            ORDER BY 1) LOOP
    IF INSTR(l_present, ',' || r.g || ',') = 0 THEN
      l_missing := l_missing || CASE WHEN l_missing IS NOT NULL THEN ', ' END || r.g;
    END IF;
  END LOOP;
  -- 09 (optional, AD/LDAP scenarios): END USER ASMITH, DDSLAB_AD_WEST_ROLE +
  -- DDSLAB_AD_EMPLOYEE_ROLE, 4 AD_* grants (counted above)
  SELECT COUNT(*) INTO l_dir_user FROM dba_end_users WHERE username = 'ASMITH';
  SELECT COUNT(*) INTO l_dir_role FROM dba_data_roles
   WHERE data_role IN ('DDSLAB_AD_WEST_ROLE', 'DDSLAB_AD_EMPLOYEE_ROLE');
  SELECT COUNT(*) INTO l_optb FROM dba_users WHERE username = 'DDSLAB_APP_USER';

  l_built := CASE WHEN l_azure > 0 AND l_iam > 0 THEN 'MIXED'
                  WHEN l_azure > 0 THEN 'ENTRA'
                  WHEN l_iam   > 0 THEN 'OCI'
                  ELSE 'NONE' END;

  IF l_roles = 0 AND l_app = 0 AND l_pool = 0 AND l_ctx = 0 AND l_grants = 0 THEN
    l_objects := 'missing';
    line('Lab objects', 'missing -> run 03, 04, 05, 06, 07');
  ELSIF l_roles = 4 AND l_app = 1 AND l_pool = 1 AND l_ctx = 1 AND l_grants = 10 AND l_built IN ('ENTRA','OCI') THEN
    l_objects := 'complete';
    line('Lab objects', 'complete, built for '||l_built||
         '  (4 data roles, app identity, pool user, context, 10 policies)');
  ELSIF l_roles = 4 AND l_app = 1 AND l_pool = 1 AND l_ctx = 1 AND l_built IN ('ENTRA','OCI')
        AND l_missing IS NOT NULL AND l_missing NOT LIKE '%LAB_CTX_ATTR_ACCESS%' THEN
    -- everything but some 07 grants: a rerun of 02 or 04 dropped them
    l_objects := 'policies';
    line('Lab objects', 'policies missing ('||l_grants||'/10, absent: '||l_missing||
         ') -> run 07_policies.sql');
  ELSE
    l_objects := 'partial';
    line('Lab objects', 'partial ('||l_roles||'/4 data roles, '||l_app||'/1 app identity, '||
         l_pool||'/1 pool user, '||l_ctx||'/1 context, '||l_grants||'/10 policies'||
         CASE WHEN l_missing IS NOT NULL THEN ' - absent: '||l_missing END||
         CASE WHEN l_built = 'MIXED' THEN ', mappings for BOTH IdPs' END||
         ') -> run 99_teardown.sql, then 02..07');
  END IF;

  -- 4. token logon form (option b shadows option c)
  IF l_optb = 1 THEN
    line('Token logon form', 'option b  (global user DDSLAB_APP_USER present - it shadows DDSLAB_APP; '||
         'run 05b_iam_pool_account.sql <env> drop to return to option c)');
  ELSIF l_app = 1 THEN
    line('Token logon form', 'option c  (application identity DDSLAB_APP; DDSLAB_APP_USER absent)');
  ELSE
    line('Token logon form', 'none  (no DDSLAB_APP, no DDSLAB_APP_USER)');
  END IF;

  -- 4b. directory end user (09) - optional, only the AD/LDAP scenarios need it
  IF l_dir_user = 1 AND l_dir_role = 2 AND l_dir_grants = 4 THEN
    line('Directory end user', 'present  (END USER ASMITH, DDSLAB_AD_WEST_ROLE + DDSLAB_AD_EMPLOYEE_ROLE, 4 AD_* policies)');
  ELSIF l_dir_user = 0 AND l_dir_role = 0 AND l_dir_grants = 0 THEN
    line('Directory end user', 'absent  (run 09_directory_end_user.sql for the AD/LDAP scenarios)');
  ELSE
    line('Directory end user', 'partial ('||l_dir_user||'/1 end user, '||l_dir_role||'/2 AD roles, '||
         l_dir_grants||'/4 policies) -> run 09_directory_end_user.sql');
  END IF;

  -- 5. other labs on this PDB (ADV5 / ADV6 python labs)
  SELECT LISTAGG(n, ', ') WITHIN GROUP (ORDER BY n) INTO l_other
    FROM (SELECT DISTINCT SUBSTR(x, 1, 4) AS n FROM (
            SELECT data_role AS x FROM dba_data_roles WHERE data_role LIKE 'ADV%'
            UNION ALL SELECT application_name FROM dba_application_identities WHERE application_name LIKE 'ADV%'
            UNION ALL SELECT role FROM dba_roles WHERE role LIKE 'ADV%'
            UNION ALL SELECT username FROM dba_users WHERE username LIKE 'ADV%'
            UNION ALL SELECT context_owner FROM dba_end_user_context_definitions WHERE context_owner LIKE 'ADV%'
            UNION ALL SELECT owner FROM dba_data_grants WHERE owner LIKE 'ADV%'));
  IF l_other IS NULL THEN
    line('Other labs', 'none');
  ELSE
    line('Other labs', l_other||' present -> run 00_remove_other_labs.sql (their IdP mappings collide with this lab)');
  END IF;

  -- 6. next step
  l_lower := LOWER(l_idp);
  IF l_other IS NOT NULL THEN
    l_next := 'run 00_remove_other_labs.sql first';
  ELSIF l_idp = 'NONE' THEN
    l_next := 'run 01_idp_switch.sql <env> entra|oci to bind the PDB to an identity provider';
  ELSIF l_schema = 0 OR l_objects = 'missing' THEN
    l_next := 'run 02..07 with '||l_lower;
  ELSIF l_objects = 'policies' THEN
    l_next := 'run 07_policies.sql (re-creates the absent data grants; nothing else needed)';
  ELSIF l_objects = 'partial' THEN
    l_next := 'run 99_teardown.sql, then 02..07 with '||l_lower;
  ELSIF l_built <> l_idp THEN
    l_next := 'lab mappings are for '||l_built||' but the PDB is bound to '||l_idp||
              ' -> run 03 '||l_lower||' and 04 '||l_lower;
  ELSE
    l_next := 'ready for '||l_idp||' tests.';
  END IF;
  line('Next step', l_next);
END;
/
