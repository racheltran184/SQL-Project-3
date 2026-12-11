-- =====================================================================
-- Range Review: did the shelf-space reviews work?
-- Step 3: before-and-after results at category, brand, product, store
-- and cohort level.
--
-- MySQL 8. Run 01_create_and_load.sql first; 02_checks.sql is optional.
-- Each block starts with "-- @name <block>"; "Expect:" gives the result on
-- the data in this repository.
--
-- Method, decided once and used everywhere:
--   * Windows. Each category has its own comparison period (dim_category,
--     in weeks). Before = that many weeks up to the day before the review;
--     after = that many weeks from the review date. Equal lengths, so growth
--     is the same on totals or weekly averages. Weekly average = total / weeks.
--   * Space. Before = the snapshot for the month before the review month;
--     after = the snapshot for the review month. The review-month snapshot
--     already shows the new space (see audit_review_month_snapshot).
--   * Sales. Every sales row counts, returns included, rounded only at the end.
--   * Growth = after / before - 1. Space moved = sum of |change in cm| / 2,
--     divided by the space before: the share of shelf that changed hands.
--   * Removed products are read from the space table (on the shelf before,
--     on no shelf after), not from dim_product.status, which shows only the
--     status as of November 2026. Both give the same five products here.
-- =====================================================================

USE range_review;

-- @name setup_review_window
-- The five reviews in scope, with their windows. Other reviews in dim_review
-- (11 of them) are outside the question.
CREATE OR REPLACE VIEW v_review_window AS
SELECT r.category_id,
       c.category_name,
       r.review_date,
       r.review_month,
       c.category_period                                              AS weeks,
       r.review_date - INTERVAL c.category_period WEEK                AS before_start,
       r.review_date - INTERVAL 1 DAY                                 AS before_end,
       r.review_date                                                  AS after_start,
       r.review_date + INTERVAL c.category_period WEEK - INTERVAL 1 DAY AS after_end,
       r.review_month - INTERVAL 1 MONTH                              AS space_month_before,
       r.review_month                                                 AS space_month_after
FROM dim_review r
JOIN dim_category c ON c.category_id = r.category_id
WHERE (r.category_id, r.review_date) IN (
  ('C01', '2025-10-06'),   -- baby food
  ('C02', '2025-11-03'),   -- cat food
  ('C03', '2026-08-01'),   -- ice cream
  ('C04', '2025-07-07'),   -- coffee
  ('C05', '2026-04-06'));  -- sunscreen

-- @name setup_review_base
-- One row per review x store x product: sales and units in each window, the
-- part of them that has a space row in the same month ("on plan"), and space
-- and facings before and after. Every result below reads from this table.
-- Expect: 635 rows (130 store-products in cat food and coffee, 125 in the others);
--         75 removed store-products: 5 products, each removed from all 15 stores.
DROP TABLE IF EXISTS review_base;
CREATE TABLE review_base (
  category_id        CHAR(3)       NOT NULL,
  store_id           CHAR(3)       NOT NULL,
  product_id         CHAR(5)       NOT NULL,
  range_change       VARCHAR(10)   NOT NULL,   -- continuing / removed / added, from space
  sales_before       DECIMAL(14,4) NOT NULL,
  sales_after        DECIMAL(14,4) NOT NULL,
  units_before       INT           NOT NULL,
  units_after        INT           NOT NULL,
  plan_sales_before  DECIMAL(14,4) NOT NULL,   -- sales with a space row that month
  plan_sales_after   DECIMAL(14,4) NOT NULL,
  cm_before          DECIMAL(8,1)  NOT NULL,
  cm_after           DECIMAL(8,1)  NOT NULL,
  facings_before     INT           NOT NULL,
  facings_after      INT           NOT NULL,
  PRIMARY KEY (category_id, store_id, product_id)
);
INSERT INTO review_base
SELECT category_id, store_id, product_id,
       CASE WHEN SUM(SUM(cm_before)) OVER w > 0 AND SUM(SUM(cm_after)) OVER w = 0 THEN 'removed'
            WHEN SUM(SUM(cm_before)) OVER w = 0 AND SUM(SUM(cm_after)) OVER w > 0 THEN 'added'
            ELSE 'continuing' END,
       SUM(sales_before), SUM(sales_after), SUM(units_before), SUM(units_after),
       SUM(plan_sales_before), SUM(plan_sales_after),
       SUM(cm_before), SUM(cm_after), SUM(facings_before), SUM(facings_after)
FROM (
  -- sales rows inside either window
  SELECT w.category_id, f.store_id, f.product_id,
         IF(f.date <  w.review_date, f.sales_amount, 0)                            AS sales_before,
         IF(f.date >= w.review_date, f.sales_amount, 0)                            AS sales_after,
         IF(f.date <  w.review_date, f.units, 0)                                   AS units_before,
         IF(f.date >= w.review_date, f.units, 0)                                   AS units_after,
         IF(f.date <  w.review_date AND ps.product_id IS NOT NULL, f.sales_amount, 0) AS plan_sales_before,
         IF(f.date >= w.review_date AND ps.product_id IS NOT NULL, f.sales_amount, 0) AS plan_sales_after,
         0 AS cm_before, 0 AS cm_after, 0 AS facings_before, 0 AS facings_after
  FROM v_review_window w
  JOIN dim_product p      ON p.category_id = w.category_id
  JOIN fact_performance f ON f.product_id = p.product_id
                         AND f.date BETWEEN w.before_start AND w.after_end
  LEFT JOIN dim_product_space ps
         ON ps.store_id = f.store_id AND ps.product_id = f.product_id
        AND ps.snapshot_month = f.date - INTERVAL (DAYOFMONTH(f.date) - 1) DAY
  UNION ALL
  -- space rows for the month before the review month and the review month
  SELECT w.category_id, ps.store_id, ps.product_id,
         0, 0, 0, 0, 0, 0,
         IF(ps.snapshot_month = w.space_month_before, ps.product_linear, 0),
         IF(ps.snapshot_month = w.space_month_after,  ps.product_linear, 0),
         IF(ps.snapshot_month = w.space_month_before, ps.facings, 0),
         IF(ps.snapshot_month = w.space_month_after,  ps.facings, 0)
  FROM v_review_window w
  JOIN dim_product_space ps
    ON ps.category_id = w.category_id
   AND ps.snapshot_month IN (w.space_month_before, w.space_month_after)
) x
GROUP BY category_id, store_id, product_id
WINDOW w AS (PARTITION BY category_id, product_id);
SELECT COUNT(*) AS review_base_rows,
       SUM(range_change = 'removed') AS removed_store_products,
       COUNT(DISTINCT CASE WHEN range_change = 'removed' THEN product_id END) AS removed_products
FROM review_base;

-- @name review_windows
-- Expect: 26-week windows for baby food, cat food and coffee; 13 weeks for ice
--         cream and sunscreen. Ice cream's review is a Saturday, the 1st of August.
SELECT category_name AS category, review_date, DAYNAME(review_date) AS review_day, weeks,
       before_start, before_end, after_start, after_end,
       space_month_before, space_month_after
FROM v_review_window
ORDER BY category_id;

-- @name check_removed_vs_status
-- Products removed at the review (from space) against dim_product.status.
-- Expect: 5 products, one a category, every one with status 'deleted'.
SELECT b.category_id, b.product_id, p.product_name, p.status,
       COUNT(*) AS stores_removed_from
FROM review_base b
JOIN dim_product p ON p.product_id = b.product_id
WHERE b.range_change = 'removed'
GROUP BY b.category_id, b.product_id, p.product_name, p.status
ORDER BY b.category_id;

-- @name category_results
-- Question 1 at category level: every sales row, returns included.
-- Expect (sales growth): baby food +3.2%, cat food +4.7%, ice cream +43.0%,
--         coffee -0.9%, sunscreen -52.5%. Space growth 0.0% everywhere: a review
--         only moves space between products. Space moved 10.6% to 19.0%.
SELECT w.category_name                                                     AS category,
       w.review_date,
       w.weeks,
       ROUND(SUM(b.sales_before) / w.weeks, 0)                             AS sales_wk_before,
       ROUND(SUM(b.sales_after)  / w.weeks, 0)                             AS sales_wk_after,
       ROUND(100 * (SUM(b.sales_after) / SUM(b.sales_before) - 1), 1)      AS sales_growth_pct,
       ROUND(SUM(b.units_before) / w.weeks, 0)                             AS units_wk_before,
       ROUND(SUM(b.units_after)  / w.weeks, 0)                             AS units_wk_after,
       ROUND(100 * (SUM(b.units_after) / SUM(b.units_before) - 1), 1)      AS units_growth_pct,
       SUM(b.cm_before)                                                    AS space_cm_before,
       SUM(b.cm_after)                                                     AS space_cm_after,
       ROUND(100 * (SUM(b.cm_after) / SUM(b.cm_before) - 1), 1)            AS space_growth_pct,
       ROUND(100 * SUM(ABS(b.cm_after - b.cm_before)) / 2 / SUM(b.cm_before), 1) AS space_moved_pct
FROM review_base b
JOIN v_review_window w ON w.category_id = b.category_id
GROUP BY w.category_id, w.category_name, w.review_date, w.weeks
ORDER BY w.category_id;

-- @name category_methods
-- How the removed product changes the answer. Three defensible readings:
--   all products:     every sales row (the true category result)
--   continuing range: the removed product left out of both windows (like for like)
--   on plan only:     only sales with a space row that month (what an inner join
--                     between sales and space returns: it drops leftover stock)
-- Expect: coffee -0.9% / +6.1% / -3.5%; the removed capsules were 9.3% of coffee
--         sales before and still sold 31% of their before-window sales after.
SELECT w.category_name                                                          AS category,
       ROUND(100 * (SUM(b.sales_after) / SUM(b.sales_before) - 1), 1)           AS all_products_pct,
       ROUND(100 * (SUM(IF(b.range_change = 'continuing', b.sales_after, 0))
                  / SUM(IF(b.range_change = 'continuing', b.sales_before, 0)) - 1), 1) AS continuing_range_pct,
       ROUND(100 * (SUM(b.plan_sales_after) / SUM(b.plan_sales_before) - 1), 1) AS on_plan_only_pct,
       ROUND(100 * (SUM(IF(b.range_change = 'continuing', b.cm_after, 0))
                  / SUM(IF(b.range_change = 'continuing', b.cm_before, 0)) - 1), 1)    AS continuing_space_growth_pct,
       ROUND(100 * SUM(IF(b.range_change = 'removed', b.sales_before, 0))
                 / SUM(b.sales_before), 1)                                       AS removed_share_before_pct,
       ROUND(100 * SUM(IF(b.range_change = 'removed', b.sales_after, 0))
                 / SUM(IF(b.range_change = 'removed', b.sales_before, 0)), 1)    AS removed_after_vs_before_pct
FROM review_base b
JOIN v_review_window w ON w.category_id = b.category_id
GROUP BY w.category_id, w.category_name
ORDER BY w.category_id;

-- @name brand_results
-- Brand level: weekly sales and space, growth, and share of the category.
-- Expect: Kitbury space -31.6% and sales -24.7%; Purr Royale space +47.2% and
--         sales +26.7%; Whiskerly space +26.8% and sales +15.1%.
WITH brand AS (
  SELECT b.category_id, p.brand,
         SUM(b.sales_before) AS sales_before, SUM(b.sales_after) AS sales_after,
         SUM(b.units_before) AS units_before, SUM(b.units_after) AS units_after,
         SUM(b.cm_before)    AS cm_before,    SUM(b.cm_after)    AS cm_after
  FROM review_base b
  JOIN dim_product p ON p.product_id = b.product_id
  GROUP BY b.category_id, p.brand
)
SELECT w.category_name                                                         AS category,
       br.brand,
       ROUND(br.sales_before / w.weeks, 0)                                     AS sales_wk_before,
       ROUND(br.sales_after  / w.weeks, 0)                                     AS sales_wk_after,
       ROUND(100 * (br.sales_after / br.sales_before - 1), 1)                  AS sales_growth_pct,
       ROUND(br.units_before / w.weeks, 0)                                     AS units_wk_before,
       ROUND(br.units_after  / w.weeks, 0)                                     AS units_wk_after,
       ROUND(100 * (br.units_after / br.units_before - 1), 1)                  AS units_growth_pct,
       br.cm_before                                                            AS space_cm_before,
       br.cm_after                                                             AS space_cm_after,
       ROUND(100 * (br.cm_after / br.cm_before - 1), 1)                        AS space_growth_pct,
       ROUND(100 * br.cm_before / SUM(br.cm_before) OVER c, 1)                 AS space_share_before_pct,
       ROUND(100 * br.cm_after  / SUM(br.cm_after)  OVER c, 1)                 AS space_share_after_pct,
       ROUND(100 * br.sales_before / SUM(br.sales_before) OVER c, 1)           AS sales_share_before_pct,
       ROUND(100 * br.sales_after  / SUM(br.sales_after)  OVER c, 1)           AS sales_share_after_pct
FROM brand br
JOIN v_review_window w ON w.category_id = br.category_id
WINDOW c AS (PARTITION BY br.category_id)
ORDER BY w.category_id, br.sales_before DESC;

-- @name product_results
-- Product level, all stores together. Gained or lost space is read from facings
-- (audit_facings_vs_space): a product re-fitted with the same facings can move
-- a few cm without a planned change.
-- Expect: 50 rows less the new products with no sales in the windows: 45 products.
WITH prod AS (
  SELECT b.category_id, b.product_id, MAX(b.range_change) AS range_change,
         SUM(b.sales_before) AS sales_before, SUM(b.sales_after) AS sales_after,
         SUM(b.units_before) AS units_before, SUM(b.units_after) AS units_after,
         SUM(b.cm_before)    AS cm_before,    SUM(b.cm_after)    AS cm_after,
         SUM(b.facings_before) AS facings_before, SUM(b.facings_after) AS facings_after,
         COUNT(DISTINCT IF(b.cm_before > 0, b.store_id, NULL)) AS stores_before
  FROM review_base b
  GROUP BY b.category_id, b.product_id
)
SELECT w.category_name                                                 AS category,
       pr.product_id, p.brand, p.product_name, p.price_group, pr.range_change,
       pr.stores_before                                                AS stores,
       ROUND(pr.sales_before / w.weeks, 0)                             AS sales_wk_before,
       ROUND(pr.sales_after  / w.weeks, 0)                             AS sales_wk_after,
       ROUND(100 * (pr.sales_after / pr.sales_before - 1), 1)          AS sales_growth_pct,
       ROUND(pr.units_before / w.weeks, 0)                             AS units_wk_before,
       ROUND(pr.units_after  / w.weeks, 0)                             AS units_wk_after,
       ROUND(100 * (pr.units_after / pr.units_before - 1), 1)          AS units_growth_pct,
       pr.cm_before                                                    AS space_cm_before,
       pr.cm_after                                                     AS space_cm_after,
       ROUND(100 * (pr.cm_after / pr.cm_before - 1), 1)                AS space_growth_pct,
       pr.facings_before, pr.facings_after,
       CASE WHEN pr.range_change = 'removed'           THEN 'removed'
            WHEN pr.facings_after > pr.facings_before  THEN 'gained'
            WHEN pr.facings_after < pr.facings_before  THEN 'lost'
            ELSE 'held' END                                            AS space_call
FROM prod pr
JOIN v_review_window w ON w.category_id = pr.category_id
JOIN dim_product p     ON p.product_id = pr.product_id
ORDER BY w.category_id, pr.product_id;

-- @name store_results
-- Store level. Space moved is the share of the store's category shelf that
-- changed hands; "gainers" are the products that gained facings in that store.
-- Expect (baby food): Toowoomba -11.3%, the only store whose gainers shrank
--         (-5.5%); Penrith -0.2%; Joondalup +1.9%; the other twelve +2.4% to +7.3%.
WITH st AS (
  SELECT b.category_id, b.store_id,
         SUM(b.sales_before) AS sales_before, SUM(b.sales_after) AS sales_after,
         SUM(b.units_before) AS units_before, SUM(b.units_after) AS units_after,
         SUM(b.cm_before)    AS cm_before,    SUM(b.cm_after)    AS cm_after,
         SUM(ABS(b.cm_after - b.cm_before)) / 2 AS cm_moved,
         SUM(IF(b.range_change = 'continuing', b.sales_before, 0)) AS cont_before,
         SUM(IF(b.range_change = 'continuing', b.sales_after,  0)) AS cont_after,
         SUM(IF(b.facings_after > b.facings_before AND b.facings_before > 0, b.sales_before, 0)) AS gain_before,
         SUM(IF(b.facings_after > b.facings_before AND b.facings_before > 0, b.sales_after,  0)) AS gain_after,
         SUM(IF(b.range_change = 'removed', b.sales_before, 0)) AS removed_before
  FROM review_base b
  GROUP BY b.category_id, b.store_id
)
SELECT w.category_name                                              AS category,
       s.store_id, s.store_name, s.state, s.store_group,
       ROUND(st.sales_before / w.weeks, 0)                          AS sales_wk_before,
       ROUND(st.sales_after  / w.weeks, 0)                          AS sales_wk_after,
       ROUND(100 * (st.sales_after / st.sales_before - 1), 1)       AS sales_growth_pct,
       ROUND(st.units_before / w.weeks, 0)                          AS units_wk_before,
       ROUND(st.units_after  / w.weeks, 0)                          AS units_wk_after,
       ROUND(100 * (st.units_after / st.units_before - 1), 1)       AS units_growth_pct,
       st.cm_before                                                 AS space_cm_before,
       st.cm_after                                                  AS space_cm_after,
       ROUND(100 * (st.cm_after / st.cm_before - 1), 1)             AS space_growth_pct,
       ROUND(100 * st.cm_moved / st.cm_before, 1)                   AS space_moved_pct,
       ROUND(100 * (st.cont_after / st.cont_before - 1), 1)         AS continuing_growth_pct,
       ROUND(100 * (st.gain_after / st.gain_before - 1), 1)         AS gainers_growth_pct,
       ROUND(100 * st.removed_before / st.sales_before, 1)          AS removed_share_before_pct
FROM st
JOIN v_review_window w ON w.category_id = st.category_id
JOIN dim_store s       ON s.store_id = st.store_id
ORDER BY w.category_id, st.store_id;

-- @name cohort_results
-- The same growth by store group, state and price group.
-- Expect: budget stores were flat in baby food (-0.4%) and cat food (-0.2%)
--         while base and premium stores grew 4.3% to 8.4%.
WITH tagged AS (
  SELECT b.*, s.store_group, s.state, p.price_group
  FROM review_base b
  JOIN dim_store s   ON s.store_id = b.store_id
  JOIN dim_product p ON p.product_id = b.product_id
),
cohorts AS (
  SELECT category_id, 'store group' AS cohort_type, store_group AS cohort,
         SUM(sales_before) AS sb, SUM(sales_after) AS sa, SUM(cm_before) AS cb, SUM(cm_after) AS ca,
         SUM(IF(range_change = 'continuing', sales_before, 0)) AS cont_b,
         SUM(IF(range_change = 'continuing', sales_after, 0))  AS cont_a,
         COUNT(DISTINCT store_id) AS stores
  FROM tagged GROUP BY category_id, store_group
  UNION ALL
  SELECT category_id, 'state', state,
         SUM(sales_before), SUM(sales_after), SUM(cm_before), SUM(cm_after),
         SUM(IF(range_change = 'continuing', sales_before, 0)),
         SUM(IF(range_change = 'continuing', sales_after, 0)),
         COUNT(DISTINCT store_id)
  FROM tagged GROUP BY category_id, state
  UNION ALL
  SELECT category_id, 'price group', price_group,
         SUM(sales_before), SUM(sales_after), SUM(cm_before), SUM(cm_after),
         SUM(IF(range_change = 'continuing', sales_before, 0)),
         SUM(IF(range_change = 'continuing', sales_after, 0)),
         COUNT(DISTINCT store_id)
  FROM tagged GROUP BY category_id, price_group
)
SELECT w.category_name                                         AS category,
       c.cohort_type, c.cohort, c.stores,
       ROUND(c.sb / w.weeks, 0)                                AS sales_wk_before,
       ROUND(c.sa / w.weeks, 0)                                AS sales_wk_after,
       ROUND(100 * (c.sa / c.sb - 1), 1)                       AS sales_growth_pct,
       ROUND(100 * (c.cont_a / c.cont_b - 1), 1)               AS continuing_growth_pct,
       ROUND(100 * (c.ca / c.cb - 1), 1)                       AS space_growth_pct
FROM cohorts c
JOIN v_review_window w ON w.category_id = c.category_id
ORDER BY w.category_id, c.cohort_type, c.cohort;
