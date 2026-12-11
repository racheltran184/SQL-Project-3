-- =====================================================================
-- Range Review: did the shelf-space reviews work?
-- Step 1 of 2: create the `range_review` database and load the CSVs.
--
-- MySQL 8. Run from the repository root, so the data/ paths resolve:
--   mysql --local-infile=1 -u <user> -p < sql/01_create_and_load.sql
--
-- LOAD DATA LOCAL needs local_infile switched on at both ends: the
-- SET GLOBAL line below does the server side (it needs an admin user),
-- and --local-infile=1 does the client side. In MySQL Workbench, add
-- OPT_LOCAL_INFILE=1 under Connection > Advanced > Others instead, and
-- replace data/ with the full path to the folder.
--
-- Six tables: one fact and five dimensions.
--   dim_store          15 stores: state and store group
--   dim_category        5 categories and their comparison period (weeks)
--   dim_product        50 products: brand, price group and range status
--   dim_review         16 category reviews, the date new space went live
--   dim_product_space  monthly shelf space: month x store x product on shelf
--   fact_performance   daily sales: day x store x product with a sale
-- =====================================================================

SET GLOBAL local_infile = 1;

DROP DATABASE IF EXISTS range_review;
CREATE DATABASE range_review CHARACTER SET utf8mb4 COLLATE utf8mb4_0900_ai_ci;
USE range_review;

-- ---------------------------------------------------------------------
-- Dimensions
-- ---------------------------------------------------------------------

CREATE TABLE dim_store (
  store_id     CHAR(3)     NOT NULL,             -- text, keeps the leading zeros
  store_name   VARCHAR(40) NOT NULL,
  state        VARCHAR(3)  NOT NULL,             -- lowercase: nsw, vic, qld, wa, sa, tas
  store_group  VARCHAR(10) NOT NULL,             -- ranging cluster
  PRIMARY KEY (store_id),
  CONSTRAINT chk_store_group CHECK (store_group IN ('budget', 'base', 'premium'))
);

CREATE TABLE dim_category (
  category_id      CHAR(3)     NOT NULL,
  category_name    VARCHAR(30) NOT NULL,
  category_period  SMALLINT    NOT NULL,         -- comparison window, in weeks
  PRIMARY KEY (category_id),
  CONSTRAINT chk_period CHECK (category_period > 0)
);

CREATE TABLE dim_product (
  product_id    CHAR(5)     NOT NULL,
  category_id   CHAR(3)     NOT NULL,
  brand         VARCHAR(40) NOT NULL,
  product_name  VARCHAR(80) NOT NULL,
  price_group   VARCHAR(12) NOT NULL,
  status        VARCHAR(10) NOT NULL,            -- as of November 2026; no history
  PRIMARY KEY (product_id),
  FOREIGN KEY (category_id) REFERENCES dim_category (category_id),
  CONSTRAINT chk_price_group CHECK (price_group IN ('value', 'mainstream', 'premium')),
  CONSTRAINT chk_status      CHECK (status IN ('existing', 'new', 'deleted'))
);

CREATE TABLE dim_review (
  category_id   CHAR(3) NOT NULL,
  review_date   DATE    NOT NULL,                -- the day the new space went live
  review_month  DATE GENERATED ALWAYS AS
                (DATE_SUB(review_date, INTERVAL DAYOFMONTH(review_date) - 1 DAY)) STORED,
  PRIMARY KEY (category_id, review_date),
  FOREIGN KEY (category_id) REFERENCES dim_category (category_id)
);

CREATE TABLE dim_product_space (
  snapshot_month   DATE         NOT NULL,        -- first day of the month
  category_id      CHAR(3)      NOT NULL,
  store_id         CHAR(3)      NOT NULL,
  product_id       CHAR(5)      NOT NULL,
  product_linear   DECIMAL(6,1) NOT NULL,        -- cm of shelf for the product
  category_linear  DECIMAL(6,1) NOT NULL,        -- cm of shelf for the whole category
  facings          SMALLINT     NOT NULL,
  PRIMARY KEY (snapshot_month, store_id, product_id),
  KEY ix_space_cat (category_id, snapshot_month),
  FOREIGN KEY (category_id) REFERENCES dim_category (category_id),
  FOREIGN KEY (store_id)    REFERENCES dim_store (store_id),
  FOREIGN KEY (product_id)  REFERENCES dim_product (product_id),
  CONSTRAINT chk_linear CHECK (product_linear > 0 AND product_linear <= category_linear),
  CONSTRAINT chk_month  CHECK (DAYOFMONTH(snapshot_month) = 1)
);

-- ---------------------------------------------------------------------
-- Fact
-- ---------------------------------------------------------------------

CREATE TABLE fact_performance (
  date          DATE          NOT NULL,          -- trading day
  store_id      CHAR(3)       NOT NULL,
  product_id    CHAR(5)       NOT NULL,
  sales_amount  DECIMAL(12,4) NOT NULL,          -- AUD excl. GST, not rounded; negative = net returns
  units         INT           NOT NULL,          -- negative = net returns
  PRIMARY KEY (date, store_id, product_id),
  KEY ix_fact_product (product_id, date),
  FOREIGN KEY (store_id)   REFERENCES dim_store (store_id),
  FOREIGN KEY (product_id) REFERENCES dim_product (product_id)
);

-- ---------------------------------------------------------------------
-- Load (order follows the foreign keys; review_month is generated)
--
-- The CSVs end each line with CRLF (Windows). The last column of every
-- file is read into @last and the trailing carriage return trimmed, so
-- the load works whether the files have CRLF or LF endings. Without the
-- trim, the CHECK constraints reject every store and product row, and
-- LOAD DATA LOCAL reports that as warnings, not errors: the tables come
-- up empty without stopping the script. The row counts below catch it.
-- ---------------------------------------------------------------------

LOAD DATA LOCAL INFILE 'data/dim_store.csv' INTO TABLE dim_store
  FIELDS TERMINATED BY ',' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (store_id, store_name, state, @last)
  SET store_group = TRIM(TRAILING '\r' FROM @last);

LOAD DATA LOCAL INFILE 'data/dim_category.csv' INTO TABLE dim_category
  FIELDS TERMINATED BY ',' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (category_id, category_name, @last)
  SET category_period = TRIM(TRAILING '\r' FROM @last);

LOAD DATA LOCAL INFILE 'data/dim_product.csv' INTO TABLE dim_product
  FIELDS TERMINATED BY ',' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (product_id, category_id, brand, product_name, price_group, @last)
  SET status = TRIM(TRAILING '\r' FROM @last);

LOAD DATA LOCAL INFILE 'data/dim_review.csv' INTO TABLE dim_review
  FIELDS TERMINATED BY ',' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (category_id, @last)
  SET review_date = TRIM(TRAILING '\r' FROM @last);

LOAD DATA LOCAL INFILE 'data/dim_product_space.csv' INTO TABLE dim_product_space
  FIELDS TERMINATED BY ',' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (snapshot_month, category_id, store_id, product_id, product_linear, category_linear, @last)
  SET facings = TRIM(TRAILING '\r' FROM @last);

LOAD DATA LOCAL INFILE 'data/fact_performance.csv' INTO TABLE fact_performance
  FIELDS TERMINATED BY ',' LINES TERMINATED BY '\n' IGNORE 1 LINES
  (date, store_id, product_id, sales_amount, @last)
  SET units = TRIM(TRAILING '\r' FROM @last);

-- Expect: 15, 5, 50, 16, 14,600 and 350,598 rows.
SELECT 'dim_store' AS table_name, COUNT(*) AS row_count FROM dim_store
UNION ALL SELECT 'dim_category',      COUNT(*) FROM dim_category
UNION ALL SELECT 'dim_product',       COUNT(*) FROM dim_product
UNION ALL SELECT 'dim_review',        COUNT(*) FROM dim_review
UNION ALL SELECT 'dim_product_space', COUNT(*) FROM dim_product_space
UNION ALL SELECT 'fact_performance',  COUNT(*) FROM fact_performance;
