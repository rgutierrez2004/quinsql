-- 07_policies.sql - DDS data grants / policies.
-- Run as SYSTEM:  quinsql file 07_policies.sql -p <SYSTEM profile>
-- Creates data grants in schema DDSLAB:
--   salesrep : customers WEST rows, DEAL_VALUE masked, RESTRICTED rows only
--              when LAB_CTX.network_zone='CORP'
--              customers DEAL_VALUE column, same row filter, only when
--              LAB_CTX.department='FINANCE'
--              orders WEST rows, amount>5000 only when LAB_CTX.clearance='L2'
--              orders WEST rows with amount <= LAB_CTX.max_amount (integer
--              attribute; default 0 -> nothing)
--              customers PUBLIC rows of LAB_CTX.limits.region with
--              deal_value <= LAB_CTX.limits.max, DEAL_VALUE masked (nested
--              object attribute; defaults "" / 0 -> nothing)
--   salesmgr : SELECT ON customers, orders (all rows)
--   catalog  : SELECT ON products   (only via DISABLED DDSLAB_CATALOG_ROLE)
--   app      : SELECT ON products with list_price <= LAB_CTX.max_amount via
--              the ENABLED DDSLAB_APP_LOGON_ROLE - the direct-app
--              (application-only context) demo: the application pushes its
--              own budget attribute; default 0 -> nothing
-- All attribute comparisons are against application-pushed values; every
-- attribute defaults to the empty value of its type (06), so nothing pushed
-- = no widening. Integer attributes compare numerically; nested object
-- attributes are addressed with dot paths (…lab_ctx.limits.max).
-- Needs: 02 (tables), 03 (roles), 04 (catalog role), 06 (context definition).
-- Re-runnable (OR REPLACE). Rerun it after any rerun of 02 (recreating the
-- tables drops the grants on them). 04 re-creates CATALOG_PROD_ACCESS and
-- APP_PROD_BUDGET itself (the DROP DATA ROLEs there drop them) - keep those
-- statements in sync with the ones below.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

CREATE OR REPLACE DATA GRANT ddslab.salesrep_cust_access
AS SELECT (ALL COLUMNS EXCEPT deal_value) ON ddslab.customers
WHERE region = 'WEST'
  AND (sensitivity = 'PUBLIC' OR ORA_END_USER_CONTEXT.ddslab.lab_ctx.network_zone = 'CORP')
TO ddslab_salesrep_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.SALESREP_CUST_ACCESS: customers WEST, DEAL_VALUE masked, RESTRICTED needs LAB_CTX.network_zone=CORP -> DDSLAB_SALESREP_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.salesrep_cust_finance
AS SELECT (deal_value) ON ddslab.customers
WHERE region = 'WEST'
  AND (sensitivity = 'PUBLIC' OR ORA_END_USER_CONTEXT.ddslab.lab_ctx.network_zone = 'CORP')
  AND ORA_END_USER_CONTEXT.ddslab.lab_ctx.department = 'FINANCE'
TO ddslab_salesrep_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.SALESREP_CUST_FINANCE: customers DEAL_VALUE, same rows, needs LAB_CTX.department=FINANCE -> DDSLAB_SALESREP_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.salesrep_ord_access
AS SELECT ON ddslab.orders
WHERE region = 'WEST'
  AND (amount <= 5000 OR ORA_END_USER_CONTEXT.ddslab.lab_ctx.clearance = 'L2')
TO ddslab_salesrep_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.SALESREP_ORD_ACCESS: orders WEST, amount>5000 needs LAB_CTX.clearance=L2 -> DDSLAB_SALESREP_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.salesrep_ord_limit
AS SELECT ON ddslab.orders
WHERE region = 'WEST'
  AND amount <= ORA_END_USER_CONTEXT.ddslab.lab_ctx.max_amount
TO ddslab_salesrep_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.SALESREP_ORD_LIMIT: orders WEST with amount <= LAB_CTX.max_amount (integer attribute) -> DDSLAB_SALESREP_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.salesrep_cust_limits
AS SELECT (ALL COLUMNS EXCEPT deal_value) ON ddslab.customers
WHERE sensitivity = 'PUBLIC'
  AND region = ORA_END_USER_CONTEXT.ddslab.lab_ctx.limits.region
  AND deal_value <= ORA_END_USER_CONTEXT.ddslab.lab_ctx.limits.max
TO ddslab_salesrep_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.SALESREP_CUST_LIMITS: customers PUBLIC of LAB_CTX.limits.region with deal_value <= LAB_CTX.limits.max (nested object attribute) -> DDSLAB_SALESREP_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.salesmgr_cust_access
AS SELECT ON ddslab.customers
WHERE 1 = 1
TO ddslab_salesmgr_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.SALESMGR_CUST_ACCESS: customers all rows -> DDSLAB_SALESMGR_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.salesmgr_ord_access
AS SELECT ON ddslab.orders
WHERE 1 = 1
TO ddslab_salesmgr_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.SALESMGR_ORD_ACCESS: orders all rows -> DDSLAB_SALESMGR_ROLE');

CREATE OR REPLACE DATA GRANT ddslab.catalog_prod_access
AS SELECT ON ddslab.products
TO ddslab_catalog_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.CATALOG_PROD_ACCESS: products -> DDSLAB_CATALOG_ROLE');

-- Application-only context demo (direct-app): the application's ENABLED
-- logon role sees products only up to the budget it pushed itself as
-- LAB_CTX.max_amount. Default 0 -> no rows; max_amount=20 -> 2 rows;
-- max_amount=9000 -> all 6. Requesting DDSLAB_CATALOG_ROLE (above) lifts
-- the limit entirely: roles vs attributes on the same table.
CREATE OR REPLACE DATA GRANT ddslab.app_prod_budget
AS SELECT ON ddslab.products
WHERE list_price <= ORA_END_USER_CONTEXT.ddslab.lab_ctx.max_amount
TO ddslab_app_logon_role;
EXEC DBMS_OUTPUT.PUT_LINE('created DATA GRANT DDSLAB.APP_PROD_BUDGET: products with list_price <= LAB_CTX.max_amount -> DDSLAB_APP_LOGON_ROLE (application-only context)');
