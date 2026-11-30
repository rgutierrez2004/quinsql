-- 05_pool_account.sql - P3, official option a: password pool user.
-- Run as SYSTEM:  quinsql file 05_pool_account.sql -p <SYSTEM profile>
-- Creates: user DDSLAB_POOL IDENTIFIED BY <prompted password> with
--          CREATE SESSION + CREATE END USER SECURITY CONTEXT.
-- The password is prompted for (HIDE) and never stored in the script.
-- Re-runnable.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

ACCEPT pool_password CHAR PROMPT 'Password for DDSLAB_POOL: ' HIDE

BEGIN
  EXECUTE IMMEDIATE 'DROP USER ddslab_pool CASCADE';
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE = -1940 THEN
      DBMS_OUTPUT.PUT_LINE('ORA-01940: user connected - close the QuinSQL session first');
      RAISE;
    ELSIF SQLCODE <> -1918 THEN RAISE; END IF;  -- ORA-01918 user does not exist
END;
/

CREATE USER ddslab_pool IDENTIFIED BY "&pool_password";
EXEC DBMS_OUTPUT.PUT_LINE('created USER DDSLAB_POOL (password authenticated)');

GRANT CREATE SESSION TO ddslab_pool;
GRANT CREATE END USER SECURITY CONTEXT TO ddslab_pool;
EXEC DBMS_OUTPUT.PUT_LINE('granted CREATE SESSION, CREATE END USER SECURITY CONTEXT to DDSLAB_POOL');
