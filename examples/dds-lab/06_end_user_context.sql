-- 06_end_user_context.sql - P4: end-user context definition + attribute
-- access grant.
-- Run as SYSTEM:  quinsql file 06_end_user_context.sql -p <SYSTEM profile>
-- Creates: END USER CONTEXT DDSLAB.LAB_CTX - string attributes department,
--            network_zone and clearance (default ""), plus the two other
--            attribute types the definition grammar allows (SQL Reference,
--            CREATE END USER CONTEXT: "integer" | "string" | "object"):
--            max_amount (integer, default 0) and limits (object with the
--            nested attributes region: string "" and max: integer 0).
--            "number", "boolean" and "array" are NOT accepted as attribute
--            types (ORA-52652); an object takes "properties", no "default".
--          Zero-trust defaults: an attribute that is not pushed must never
--          widen access, so every default is the "empty" value of its type
--          and the 07 predicates only match real values the application
--          pushed. These attributes carry information that is NOT in the
--          token's group claim (department of the end user, network zone of
--          the session, order clearance level, per-session limits).
--          DATA GRANT DDSLAB.LAB_CTX_ATTR_ACCESS on SYS.END_USER_CONTEXT
--            restricted to the DDSLAB.LAB_CTX row, to the two data roles
--            that read attributes on behalf of an end user (SALESREP,
--            SALESMGR) and to the application's own logon role, so a
--            direct-app session (application or agent acting as itself)
--            can push and read attributes too - the application-only
--            context form. 04 drops and re-creates the logon role, so it
--            re-creates this grant as well; keep the two in sync.
-- Missing grant  -> ORA-01031 when the attribute is read.
-- Attribute not in the JSON schema -> ORA-52659.
-- Needs ADMINISTER ANY DATA GRANT (SYSTEM/DBA has it) for the SYS object.
-- Re-runnable (OR REPLACE).

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

CREATE OR REPLACE END USER CONTEXT ddslab.lab_ctx
USING JSON SCHEMA
'{"type":"object","properties":{"department":{"type":"string","default":""},"network_zone":{"type":"string","default":""},"clearance":{"type":"string","default":""},"max_amount":{"type":"integer","default":0},"limits":{"type":"object","properties":{"region":{"type":"string","default":""},"max":{"type":"integer","default":0}}}}}';
EXEC DBMS_OUTPUT.PUT_LINE('created END USER CONTEXT DDSLAB.LAB_CTX (department, network_zone, clearance: string ""; max_amount: integer 0; limits: object {region: string "", max: integer 0} - zero trust)');

CREATE OR REPLACE DATA GRANT ddslab.lab_ctx_attr_access
AS SELECT ON SYS.END_USER_CONTEXT
WHERE OWNER = 'DDSLAB' AND NAME = 'LAB_CTX'
TO ddslab_salesrep_role, ddslab_salesmgr_role, ddslab_app_logon_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.LAB_CTX_ATTR_ACCESS on SYS.END_USER_CONTEXT (OWNER=DDSLAB, NAME=LAB_CTX) to DDSLAB_SALESREP_ROLE, DDSLAB_SALESMGR_ROLE, DDSLAB_APP_LOGON_ROLE');
