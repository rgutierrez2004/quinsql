-- 05b_iam_pool_account.sql - P3b, official option b: IAM-authenticated pool
-- user (Entra only - there is no OCI counterpart).
-- Run as SYSTEM:
--   quinsql file 05b_iam_pool_account.sql lab_env.dbsrv26.sql create -p <SYSTEM profile>
--   quinsql file 05b_iam_pool_account.sql lab_env.dbsrv26.sql drop   -p <SYSTEM profile>
-- create: user DDSLAB_APP_USER IDENTIFIED GLOBALLY AS 'AZURE_CLIENT_ID=<client id>'
--         with CREATE SESSION + CREATE END USER SECURITY CONTEXT.
--         While it exists it SHADOWS the application identity for the same
--         client id (option c) - create only for option-b tests, drop after.
-- drop  : removes the user. Fails with ORA-01940 if a session still uses it -
--         close the QuinSQL session first.
-- Re-runnable.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

@@&1

DECLARE
  l_action VARCHAR2(10) := LOWER('&2');
BEGIN
  IF l_action NOT IN ('create','drop') THEN
    RAISE_APPLICATION_ERROR(-20900,
      'usage: @05b_iam_pool_account.sql <env-file> <create|drop>  - got "'||'&2'||'"');
  END IF;
END;
/

COLUMN action NEW_VALUE action NOPRINT
SELECT LOWER('&2') AS action FROM dual;

DECLARE
  l_action VARCHAR2(10) := '&action';
BEGIN
  IF l_action = 'create' THEN
    BEGIN
      EXECUTE IMMEDIATE 'DROP USER ddslab_app_user CASCADE';
    EXCEPTION
      WHEN OTHERS THEN
        IF SQLCODE = -1940 THEN
          DBMS_OUTPUT.PUT_LINE('ORA-01940: user connected - close the QuinSQL session first');
          RAISE;
        ELSIF SQLCODE <> -1918 THEN RAISE; END IF;
    END;
    EXECUTE IMMEDIATE q'[CREATE USER ddslab_app_user IDENTIFIED GLOBALLY AS 'AZURE_CLIENT_ID=&entra_client_id']';
    DBMS_OUTPUT.PUT_LINE('created GLOBAL USER DDSLAB_APP_USER (AZURE_CLIENT_ID=&entra_client_id)');
    EXECUTE IMMEDIATE 'GRANT CREATE SESSION TO ddslab_app_user';
    EXECUTE IMMEDIATE 'GRANT CREATE END USER SECURITY CONTEXT TO ddslab_app_user';
    DBMS_OUTPUT.PUT_LINE('granted CREATE SESSION, CREATE END USER SECURITY CONTEXT to DDSLAB_APP_USER');
    DBMS_OUTPUT.PUT_LINE('NOTE: DDSLAB_APP_USER now shadows app identity DDSLAB_APP - option b is active (see 08_verify.sql)');
  ELSE
    BEGIN
      EXECUTE IMMEDIATE 'DROP USER ddslab_app_user CASCADE';
      DBMS_OUTPUT.PUT_LINE('dropped USER DDSLAB_APP_USER - option c is active again');
    EXCEPTION
      WHEN OTHERS THEN
        IF SQLCODE = -1940 THEN
          DBMS_OUTPUT.PUT_LINE('ORA-01940: cannot drop a user that is currently connected - close the QuinSQL session first');
        ELSIF SQLCODE = -1918 THEN
          DBMS_OUTPUT.PUT_LINE('USER DDSLAB_APP_USER does not exist - nothing to drop');
        ELSE
          RAISE;
        END IF;
    END;
  END IF;
END;
/
