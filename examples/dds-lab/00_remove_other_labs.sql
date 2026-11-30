-- 00_remove_other_labs.sql - OPTIONAL, DESTRUCTIVE, INTERACTIVE.
-- Removes objects left by OTHER labs on the same PDB (names ADV5_*/ADV6_*,
-- owners ADV5/ADV6) so no stale IdP mapping shadows the dds-lab objects
-- (see IDP-DDS-OCI-TEST.md / IDP-DDS-ENTRA-TEST.md, Lab scripts, and 04's duplicate-mapping pre-flight).
--
-- Usage : quinsql file 00_remove_other_labs.sql -p <SYSTEM profile>
-- Lists everything it will drop, then requires you to type  DROP  to proceed.
-- NOT re-runnable-safe for the lab itself - it only touches ADV5/ADV6 objects.
-- Drop order: data grants -> end user contexts -> application identities ->
--             data roles -> DB roles -> users/schemas -> end users.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

SET LINESIZE 200 PAGESIZE 100
COLUMN object_type FORMAT A24
COLUMN object_name FORMAT A60

PROMPT === objects owned by / named ADV5* or ADV6* that will be dropped ===

SELECT 'DATA GRANT'      AS object_type, owner||'.'||grant_name  AS object_name
  FROM dba_data_grants
 WHERE owner IN ('ADV5','ADV6') OR grant_name LIKE 'ADV5\_%' ESCAPE '\' OR grant_name LIKE 'ADV6\_%' ESCAPE '\'
UNION ALL
SELECT 'END USER CONTEXT', context_owner||'.'||context_name
  FROM dba_end_user_context_definitions
 WHERE context_owner IN ('ADV5','ADV6') OR context_name LIKE 'ADV%'
UNION ALL
SELECT 'APP IDENTITY', application_name
  FROM dba_application_identities
 WHERE application_name LIKE 'ADV%'
UNION ALL
SELECT 'DATA ROLE', data_role
  FROM dba_data_roles
 WHERE data_role LIKE 'ADV%'
UNION ALL
SELECT 'DB ROLE', role
  FROM dba_roles
 WHERE role LIKE 'ADV%'
UNION ALL
SELECT 'USER/SCHEMA', username
  FROM dba_users
 WHERE username LIKE 'ADV%'
UNION ALL
SELECT 'END USER', username
  FROM dba_end_users
 WHERE username LIKE 'ADV%'
 ORDER BY 1, 2;

PROMPT
ACCEPT confirm CHAR PROMPT 'Type DROP to remove these objects: '

VARIABLE go_ahead VARCHAR2(5)
BEGIN
  IF UPPER('&confirm') = 'DROP' THEN
    :go_ahead := 'YES';
  ELSE
    :go_ahead := 'NO';
    DBMS_OUTPUT.PUT_LINE('aborted - nothing was dropped');
  END IF;
END;
/

-- best-effort drops: print failures, keep going
WHENEVER SQLERROR CONTINUE
DECLARE
  PROCEDURE run_ddl(ddl IN VARCHAR2) IS
  BEGIN
    EXECUTE IMMEDIATE ddl;
    DBMS_OUTPUT.PUT_LINE('dropped: '||ddl);
  EXCEPTION
    WHEN OTHERS THEN
      DBMS_OUTPUT.PUT_LINE('FAILED ('||SQLCODE||'): '||ddl||' - '||SQLERRM);
  END;
BEGIN
  IF :go_ahead <> 'YES' THEN
    RETURN;
  END IF;

  -- 1. data grants
  FOR r IN (SELECT DISTINCT owner, grant_name FROM dba_data_grants
             WHERE owner IN ('ADV5','ADV6') OR grant_name LIKE 'ADV%') LOOP
    run_ddl('DROP DATA GRANT '||r.owner||'.'||r.grant_name);
  END LOOP;

  -- 2. end user contexts
  FOR r IN (SELECT context_owner, context_name FROM dba_end_user_context_definitions
             WHERE context_owner IN ('ADV5','ADV6') OR context_name LIKE 'ADV%') LOOP
    run_ddl('DROP END USER CONTEXT '||r.context_owner||'.'||r.context_name);
  END LOOP;

  -- 3. application identities
  FOR r IN (SELECT application_name FROM dba_application_identities
             WHERE application_name LIKE 'ADV%') LOOP
    run_ddl('DROP APPLICATION IDENTITY '||r.application_name);
  END LOOP;

  -- 4. data roles
  FOR r IN (SELECT data_role FROM dba_data_roles WHERE data_role LIKE 'ADV%') LOOP
    run_ddl('DROP DATA ROLE '||r.data_role);
  END LOOP;

  -- 5. DB roles
  FOR r IN (SELECT role FROM dba_roles WHERE role LIKE 'ADV%') LOOP
    run_ddl('DROP ROLE '||r.role);
  END LOOP;

  -- 6. users / schemas
  FOR r IN (SELECT username FROM dba_users WHERE username LIKE 'ADV%') LOOP
    run_ddl('DROP USER '||r.username||' CASCADE');
  END LOOP;

  -- 7. end users (DDS end-user identities not covered above)
  FOR r IN (SELECT username FROM dba_end_users WHERE username LIKE 'ADV%') LOOP
    run_ddl('DROP END USER '||r.username);
  END LOOP;

  DBMS_OUTPUT.PUT_LINE('=== remove-other-labs complete ===');
END;
/
WHENEVER SQLERROR EXIT FAILURE
