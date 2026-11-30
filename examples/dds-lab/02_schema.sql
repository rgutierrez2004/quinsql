-- 02_schema.sql - lab schema + seed data.
-- Run as SYSTEM:  quinsql file 02_schema.sql -p <SYSTEM profile>
-- Creates: user DDSLAB (NO AUTHENTICATION - data owner only, no CREATE SESSION),
--          tables DDSLAB.CUSTOMERS / DDSLAB.ORDERS / DDSLAB.PRODUCTS with seed
--          rows in regions WEST / EAST / NORTH.
-- Re-runnable: drops and recreates DDSLAB entirely.

SET ECHO OFF FEEDBACK OFF VERIFY OFF LINESIZE 200 SERVEROUTPUT ON SIZE UNLIMITED FORMAT TRUNCATED
WHENEVER SQLERROR EXIT FAILURE

-- Guard: the DEFAULT TABLESPACE must exist.
DECLARE
  l_n NUMBER;
BEGIN
  SELECT COUNT(*) INTO l_n FROM dba_tablespaces WHERE tablespace_name = 'USERS';
  IF l_n = 0 THEN
    RAISE_APPLICATION_ERROR(-20902, 'tablespace USERS does not exist - adjust 02_schema.sql');
  END IF;
END;
/

BEGIN
  EXECUTE IMMEDIATE 'DROP USER ddslab CASCADE';
  DBMS_OUTPUT.PUT_LINE('dropped existing USER DDSLAB (recreate)');
EXCEPTION
  WHEN OTHERS THEN
    IF SQLCODE <> -1918 THEN RAISE; END IF;  -- ORA-01918 user does not exist
END;
/

CREATE USER ddslab
  NO AUTHENTICATION
  DEFAULT TABLESPACE users
  QUOTA UNLIMITED ON users;

EXEC DBMS_OUTPUT.PUT_LINE('created USER DDSLAB (NO AUTHENTICATION)');

CREATE TABLE ddslab.customers (
  customer_id  NUMBER        CONSTRAINT ddslab_cust_pk PRIMARY KEY,
  company_name VARCHAR2(100) NOT NULL,
  contact_name VARCHAR2(100),
  region       VARCHAR2(10)  NOT NULL,
  sensitivity  VARCHAR2(10)  NOT NULL,
  deal_value   NUMBER
);

CREATE TABLE ddslab.orders (
  order_id     NUMBER        CONSTRAINT ddslab_ord_pk PRIMARY KEY,
  customer_id  NUMBER        NOT NULL REFERENCES ddslab.customers(customer_id),
  region       VARCHAR2(10)  NOT NULL,
  amount       NUMBER        NOT NULL,
  order_date   DATE          NOT NULL
);

CREATE TABLE ddslab.products (
  product_id   NUMBER        CONSTRAINT ddslab_prod_pk PRIMARY KEY,
  name         VARCHAR2(100) NOT NULL,
  list_price   NUMBER        NOT NULL
);

EXEC DBMS_OUTPUT.PUT_LINE('created TABLES DDSLAB.CUSTOMERS / ORDERS / PRODUCTS');

INSERT INTO ddslab.customers VALUES ( 1,'Acme West Corp',      'Dana Reyes',   'WEST',  'RESTRICTED', 120000);
INSERT INTO ddslab.customers VALUES ( 2,'Pacific Rim Supplies','Kenji Sato',   'WEST',  'PUBLIC',      45000);
INSERT INTO ddslab.customers VALUES ( 3,'Golden Gate Logistics','Marta Vidal', 'WEST',  'RESTRICTED',  78000);
INSERT INTO ddslab.customers VALUES ( 4,'Sierra Components',   'Owen Park',    'WEST',  'PUBLIC',       9900);
INSERT INTO ddslab.customers VALUES ( 5,'Bay City Wholesale',  'Priya Nair',   'WEST',  'PUBLIC',      21000);
INSERT INTO ddslab.customers VALUES ( 6,'Empire East Trading', 'Luca Bianchi', 'EAST',  'RESTRICTED', 150000);
INSERT INTO ddslab.customers VALUES ( 7,'Hudson Valley Foods', 'Grace O''Neil','EAST',  'PUBLIC',      33500);
INSERT INTO ddslab.customers VALUES ( 8,'Atlantic Machinery',  'Tomas Silva',  'EAST',  'PUBLIC',      67000);
INSERT INTO ddslab.customers VALUES ( 9,'Capital East Retail', 'Ines Duarte',  'EAST',  'PUBLIC',      12000);
INSERT INTO ddslab.customers VALUES (10,'North Star Industrial','Erik Lund',   'NORTH', 'RESTRICTED',  89000);
INSERT INTO ddslab.customers VALUES (11,'Aurora Materials',    'Sofia Berg',   'NORTH', 'PUBLIC',      54000);
INSERT INTO ddslab.customers VALUES (12,'Polar Freight Group', 'Nils Hansen',  'NORTH', 'PUBLIC',      27500);

INSERT INTO ddslab.orders VALUES (1001, 1,'WEST', 15000, DATE '2026-01-05');
INSERT INTO ddslab.orders VALUES (1002, 1,'WEST',  8000, DATE '2026-01-19');
INSERT INTO ddslab.orders VALUES (1003, 2,'WEST',  3200, DATE '2026-02-02');
INSERT INTO ddslab.orders VALUES (1004, 2,'WEST',  4100, DATE '2026-02-14');
INSERT INTO ddslab.orders VALUES (1005, 3,'WEST', 12900, DATE '2026-03-01');
INSERT INTO ddslab.orders VALUES (1006, 4,'WEST',   750, DATE '2026-03-11');
INSERT INTO ddslab.orders VALUES (1007, 5,'WEST',  2000, DATE '2026-03-28');
INSERT INTO ddslab.orders VALUES (1008, 6,'EAST', 22000, DATE '2026-01-08');
INSERT INTO ddslab.orders VALUES (1009, 6,'EAST',  9100, DATE '2026-01-30');
INSERT INTO ddslab.orders VALUES (1010, 7,'EAST',  1800, DATE '2026-02-09');
INSERT INTO ddslab.orders VALUES (1011, 7,'EAST',  2600, DATE '2026-02-21');
INSERT INTO ddslab.orders VALUES (1012, 8,'EAST',  7300, DATE '2026-03-05');
INSERT INTO ddslab.orders VALUES (1013, 8,'EAST',  4900, DATE '2026-03-17');
INSERT INTO ddslab.orders VALUES (1014, 9,'EAST',   950, DATE '2026-04-02');
INSERT INTO ddslab.orders VALUES (1015,10,'NORTH',11000, DATE '2026-01-12');
INSERT INTO ddslab.orders VALUES (1016,10,'NORTH', 6100, DATE '2026-02-18');
INSERT INTO ddslab.orders VALUES (1017,11,'NORTH', 3800, DATE '2026-03-09');
INSERT INTO ddslab.orders VALUES (1018,11,'NORTH', 2700, DATE '2026-03-25');
INSERT INTO ddslab.orders VALUES (1019,12,'NORTH', 1400, DATE '2026-04-06');
INSERT INTO ddslab.orders VALUES (1020,12,'NORTH', 1900, DATE '2026-04-19');

INSERT INTO ddslab.products VALUES (201,'Widget Standard',   9.99);
INSERT INTO ddslab.products VALUES (202,'Widget Pro',       24.50);
INSERT INTO ddslab.products VALUES (203,'Gadget Mini',      14.75);
INSERT INTO ddslab.products VALUES (204,'Gadget Max',       49.99);
INSERT INTO ddslab.products VALUES (205,'Service Plan Basic',  199.00);
INSERT INTO ddslab.products VALUES (206,'Service Plan Plus',   499.00);

COMMIT;

EXEC DBMS_OUTPUT.PUT_LINE('seeded 12 customers (4 RESTRICTED: 2 WEST, 1 EAST, 1 NORTH) / 20 orders / 6 products - COMMIT done');
