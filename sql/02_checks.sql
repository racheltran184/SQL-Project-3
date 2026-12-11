-- =====================================================================
-- Range Review: did the shelf-space reviews work?
-- Step 2: ten checks before any number.
--
-- MySQL 8. Run 01_create_and_load.sql first.
-- Each block starts with "-- @name <block>"; the README and the notebook
-- name the block behind every check. "Expect:" gives the result on the
-- data in this repository.
-- =====================================================================

USE range_review;

-- @name audit_tables
-- Rows, keys and date range of every table.
-- Expect: 350,598 sales rows from 2024-11-01 to 2026-10-31 (24 months, 730 days);
--         14,600 space rows over the same 24 months; 15 stores, 50 products, 16 reviews.
SELECT 'fact_performance' AS table_name, COUNT(*) AS row_count,
       MIN(date) AS first_date, MAX(date) AS last_date,
       COUNT(DISTINCT store_id) AS stores, COUNT(DISTINCT product_id) AS products
FROM fact_performance
UNION ALL
SELECT 'dim_product_space', COUNT(*), MIN(snapshot_month), MAX(snapshot_month),
       COUNT(DISTINCT store_id), COUNT(DISTINCT product_id)
FROM dim_product_space
UNION ALL
SELECT 'dim_review', COUNT(*), MIN(review_date), MAX(review_date), NULL, NULL
FROM dim_review
UNION ALL
SELECT 'dim_product', COUNT(*), NULL, NULL, NULL, COUNT(DISTINCT product_id)
FROM dim_product
UNION ALL
SELECT 'dim_store', COUNT(*), NULL, NULL, COUNT(DISTINCT store_id), NULL
FROM dim_store;

-- @name audit_returns
-- Net returns: days where a product's refunds beat its sales in a store.
-- Expect: 1,674 rows (0.48%) with negative units and sales, -$20,017 in all;
--         no row with zero units, and sales always share the sign of units.
SELECT COUNT(*)                                              AS sales_rows,
       SUM(units < 0)                                        AS return_rows,
       ROUND(100 * SUM(units < 0) / COUNT(*), 2)             AS return_rows_pct,
       ROUND(SUM(CASE WHEN units < 0 THEN sales_amount END), 2) AS return_sales,
       SUM(units = 0)                                        AS zero_unit_rows,
       SUM(SIGN(units) <> SIGN(sales_amount))                AS sign_mismatch_rows
FROM fact_performance;

-- @name audit_closed_days
-- Calendar days with no sales rows in any store.
-- Expect: 4 days: Christmas Day and Good Friday in both years. They don't fall
--         evenly: baby food's and cat food's after-windows hold two each, and
--         sunscreen's before-window holds Good Friday 2026 while last year's
--         after-window holds Good Friday 2025. Growth stays on totals, as agreed;
--         trading_day_check (04_deep_dives.sql) shows the per-day version.
WITH RECURSIVE calendar AS (
  SELECT DATE('2024-11-01') AS d
  UNION ALL
  SELECT d + INTERVAL 1 DAY FROM calendar WHERE d < '2026-10-31'
)
SELECT c.d AS closed_day, DAYNAME(c.d) AS weekday
FROM calendar c
LEFT JOIN (SELECT DISTINCT date FROM fact_performance) f ON f.date = c.d
WHERE f.date IS NULL
ORDER BY c.d;

-- @name audit_decimals
-- sales_amount carries 4 decimal places: round results, never rows.
-- Expect: 347,181 of 350,598 rows (99%) carry fractions of a cent; rounding every
--         row first would add $18.51 to the two-year total of $6,721,974.22.
SELECT COUNT(*)                                                     AS sales_rows,
       SUM(sales_amount <> ROUND(sales_amount, 2))                  AS rows_finer_than_cents,
       ROUND(SUM(sales_amount), 4)                                  AS total_exact,
       ROUND(SUM(ROUND(sales_amount, 2)), 2)                        AS total_if_rows_rounded
FROM fact_performance;

-- @name audit_space_adds_up
-- In each month, store and category, product space must add up to the category space,
-- and a store's category space must never change.
-- Expect: 0 store-months where the products don't add up; 0 store-categories whose
--         category space changes; 75 store-category pairs in all.
WITH store_month AS (
  SELECT snapshot_month, store_id, category_id,
         SUM(product_linear)  AS product_cm,
         MAX(category_linear) AS category_cm,
         MIN(category_linear) AS category_cm_min
  FROM dim_product_space
  GROUP BY snapshot_month, store_id, category_id
)
SELECT COUNT(*)                                                   AS store_months,
       SUM(ROUND(product_cm, 1) <> category_cm)                   AS not_adding_up,
       SUM(category_cm <> category_cm_min)                        AS mixed_category_space,
       (SELECT COUNT(*) FROM (
          SELECT store_id, category_id
          FROM dim_product_space
          GROUP BY store_id, category_id
          HAVING MIN(category_linear) <> MAX(category_linear)) t) AS category_space_changes,
       (SELECT COUNT(DISTINCT store_id, category_id) FROM dim_product_space) AS store_category_pairs
FROM store_month;

-- @name audit_space_changes
-- Does space change anywhere other than a review month?
-- Expect: 1,697 month-on-month changes in product space, all of them in a review month.
WITH m AS (
  SELECT category_id, store_id, product_id, snapshot_month, product_linear,
         LAG(product_linear) OVER (PARTITION BY store_id, product_id ORDER BY snapshot_month) AS prev_cm
  FROM dim_product_space
)
SELECT COUNT(*)                     AS space_changes,
       SUM(r.review_month IS NULL)  AS outside_review_months
FROM m
LEFT JOIN dim_review r ON r.category_id = m.category_id AND r.review_month = m.snapshot_month
WHERE m.prev_cm IS NOT NULL AND m.prev_cm <> m.product_linear;

-- @name audit_review_month_snapshot
-- The snapshot for a review month already shows the new space, even for the days
-- of that month before the review date. Sales on those days have no space row
-- when the product was removed at the review.
-- Expect: 4 deleted products still sold on the days of the review month before the
--         review, with no space row (coffee: 6 days, $1,540.85). Ice cream's review
--         fell on the 1st, so it has no such days.
SELECT p.category_id, r.review_date, p.product_id, p.product_name,
       COUNT(*)                         AS sales_rows_before_review_in_month,
       COUNT(DISTINCT f.date)           AS days,
       ROUND(SUM(f.sales_amount), 2)    AS sales,
       SUM(ps.product_id IS NULL)       AS rows_without_space
FROM dim_review r
JOIN dim_product p       ON p.category_id = r.category_id AND p.status = 'deleted'
JOIN fact_performance f  ON f.product_id = p.product_id
                        AND f.date >= r.review_month AND f.date < r.review_date
LEFT JOIN dim_product_space ps ON ps.store_id = f.store_id AND ps.product_id = f.product_id
                              AND ps.snapshot_month = r.review_month
WHERE (r.category_id, r.review_date) IN (
  ('C01', '2025-10-06'), ('C02', '2025-11-03'), ('C03', '2026-08-01'),
  ('C04', '2025-07-07'), ('C05', '2026-04-06'))
GROUP BY p.category_id, r.review_date, p.product_id, p.product_name
ORDER BY p.category_id;

-- @name audit_sales_without_space
-- Sales rows with no space row for the same store, product and month.
-- An inner join between sales and space would drop these rows without warning.
-- Expect: 2,093 rows ($18,720.43), all from the five deleted products: the review-month
--         days above, then leftover stock after they left the shelf. Coffee capsules
--         are $15,025.95 of it, selling until 3 December 2025.
SELECT p.category_id, p.product_id, p.product_name, p.status,
       COUNT(*)                        AS rows_without_space,
       MIN(f.date)                     AS first_date,
       MAX(f.date)                     AS last_date,
       ROUND(SUM(f.sales_amount), 2)   AS sales
FROM fact_performance f
JOIN dim_product p ON p.product_id = f.product_id
LEFT JOIN dim_product_space ps
       ON ps.store_id = f.store_id AND ps.product_id = f.product_id
      AND ps.snapshot_month = f.date - INTERVAL (DAYOFMONTH(f.date) - 1) DAY
WHERE ps.product_id IS NULL
GROUP BY p.category_id, p.product_id, p.product_name, p.status
ORDER BY sales DESC;

-- @name audit_ranging
-- How many products each store carries per category, and products with no rows at all.
-- Expect: in June 2025 (no review that month), base and premium stores carry 9
--         products a category; budget stores 7 or 8, because they skip some premium
--         lines. So budget stores are compared on a smaller range.
SELECT s.store_group, ps.category_id,
       MIN(n) AS min_products, MAX(n) AS max_products, COUNT(*) AS stores
FROM (
  SELECT store_id, category_id, COUNT(*) AS n
  FROM dim_product_space
  WHERE snapshot_month = '2025-06-01'
  GROUP BY store_id, category_id
) ps
JOIN dim_store s ON s.store_id = ps.store_id
GROUP BY s.store_group, ps.category_id
ORDER BY ps.category_id, s.store_group;

-- @name audit_products_without_rows
-- Products in the product table with no sales and no space.
-- Expect: 1 product, P0030 Gelato Lane Hazelnut 500ml (status 'new'): the product
--         table is ahead of the fact table, so 'new' can't be read as 'on sale'.
SELECT p.product_id, p.product_name, p.status,
       (SELECT COUNT(*) FROM fact_performance f WHERE f.product_id = p.product_id)  AS sales_rows,
       (SELECT COUNT(*) FROM dim_product_space ps WHERE ps.product_id = p.product_id) AS space_rows
FROM dim_product p
WHERE NOT EXISTS (SELECT 1 FROM fact_performance f WHERE f.product_id = p.product_id);

-- @name audit_facings_vs_space
-- At the five analysed reviews, how far does a product's space move when its
-- facings stay the same? Products are re-fitted into the fixed category space,
-- so a few centimetres move even without a planned change.
-- Expect: same facings: -9.6% to +8.7% (2.9% on average);
--         more facings: +8.5% or more; fewer facings: -13.4% or less.
--         So "gained" and "lost" space are read from facings, not from a cm threshold.
WITH x AS (
  SELECT ps.category_id, ps.store_id, ps.product_id,
         MAX(CASE WHEN ps.snapshot_month = r.review_month - INTERVAL 1 MONTH THEN ps.product_linear END) AS cm_before,
         MAX(CASE WHEN ps.snapshot_month = r.review_month                    THEN ps.product_linear END) AS cm_after,
         MAX(CASE WHEN ps.snapshot_month = r.review_month - INTERVAL 1 MONTH THEN ps.facings END)        AS facings_before,
         MAX(CASE WHEN ps.snapshot_month = r.review_month                    THEN ps.facings END)        AS facings_after
  FROM dim_review r
  JOIN dim_product_space ps
    ON ps.category_id = r.category_id
   AND ps.snapshot_month IN (r.review_month - INTERVAL 1 MONTH, r.review_month)
  WHERE (r.category_id, r.review_date) IN (
    ('C01', '2025-10-06'), ('C02', '2025-11-03'), ('C03', '2026-08-01'),
    ('C04', '2025-07-07'), ('C05', '2026-04-06'))
  GROUP BY ps.category_id, ps.store_id, ps.product_id
)
SELECT CASE WHEN cm_after IS NULL               THEN 'removed'
            WHEN facings_after = facings_before THEN 'same facings'
            WHEN facings_after > facings_before THEN 'more facings'
            ELSE 'fewer facings' END                         AS facings_change,
       COUNT(*)                                              AS store_products,
       ROUND(100 * MIN(cm_after / cm_before - 1), 1)         AS min_cm_change_pct,
       ROUND(100 * MAX(cm_after / cm_before - 1), 1)         AS max_cm_change_pct,
       ROUND(100 * AVG(ABS(cm_after / cm_before - 1)), 1)    AS mean_abs_change_pct
FROM x
GROUP BY facings_change
ORDER BY store_products DESC;
