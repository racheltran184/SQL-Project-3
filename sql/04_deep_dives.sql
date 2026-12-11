-- =====================================================================
-- Range Review: did the shelf-space reviews work?
-- Step 4: deep dives behind each verdict.
--
-- MySQL 8. Run 03_before_after.sql first (it builds v_review_window and
-- review_base). Each block starts with "-- @name <block>"; "Expect:" gives
-- the result on the data in this repository.
--
--   Season       seasonality_yoy, trading_day_check, season_strength,
--                seasonal_weekly_ty_ly, seasonal_brand_yoy, weekly_category_sales
--   Cat food     kitbury_weekly, catfood_brand_trend, catfood_store_groups
--   Baby food    babyfood_store_timing, babyfood_store_weekly,
--                babyfood_other_categories
--   Coffee       coffee_leftover_weekly, coffee_recapture, coffee_same_weeks
-- =====================================================================

USE range_review;

-- ---------------------------------------------------------------------
-- Season: compare each window with the same weeks a year earlier
-- ---------------------------------------------------------------------

-- @name seasonality_yoy
-- Each window against the same 7-day-aligned weeks 52 weeks earlier, where the
-- data reaches back that far (it starts on 1 November 2024: only ice cream and
-- sunscreen have a full year behind both windows).
--   last year's swing      = after(LY) / before(LY) - 1: what the season alone did
--   season-adjusted growth = (1 + growth) / (1 + last year's swing) - 1
--                          = (1 + YoY after) / (1 + YoY before) - 1
-- Expect: ice cream +43.0% raw, last year's same weeks +42.9%: season-adjusted
--         +0.0%. Sunscreen -52.5% raw, last year -54.6%: season-adjusted +4.6%.
WITH ly AS (
  SELECT w.*,
         w.before_start - INTERVAL 52 WEEK AS ly_before_start,
         w.before_end   - INTERVAL 52 WEEK AS ly_before_end,
         w.after_start  - INTERVAL 52 WEEK AS ly_after_start,
         w.after_end    - INTERVAL 52 WEEK AS ly_after_end,
         (w.before_start - INTERVAL 52 WEEK) >= (SELECT MIN(date) FROM fact_performance) AS has_ly
  FROM v_review_window w
),
s AS (
  SELECT ly.category_id,
         SUM(IF(f.date BETWEEN ly.before_start    AND ly.before_end,    f.sales_amount, 0)) AS before_ty,
         SUM(IF(f.date BETWEEN ly.after_start     AND ly.after_end,     f.sales_amount, 0)) AS after_ty,
         SUM(IF(f.date BETWEEN ly.ly_before_start AND ly.ly_before_end, f.sales_amount, 0)) AS before_ly,
         SUM(IF(f.date BETWEEN ly.ly_after_start  AND ly.ly_after_end,  f.sales_amount, 0)) AS after_ly
  FROM ly
  JOIN dim_product p      ON p.category_id = ly.category_id
  JOIN fact_performance f ON f.product_id = p.product_id
                         AND f.date BETWEEN ly.ly_before_start AND ly.after_end
  GROUP BY ly.category_id
)
SELECT ly.category_name                                                     AS category,
       ly.review_date, ly.weeks,
       IF(ly.has_ly, CONCAT(ly.ly_before_start, ' to ', ly.ly_after_end), 'not in data') AS last_year_weeks,
       ROUND(100 * (s.after_ty / s.before_ty - 1), 1)                       AS growth_pct,
       IF(ly.has_ly, ROUND(100 * (s.after_ly / s.before_ly - 1), 1), NULL)  AS last_year_swing_pct,
       IF(ly.has_ly, ROUND(100 * (s.before_ty / s.before_ly - 1), 1), NULL) AS yoy_before_pct,
       IF(ly.has_ly, ROUND(100 * (s.after_ty / s.after_ly - 1), 1), NULL)   AS yoy_after_pct,
       IF(ly.has_ly, ROUND(100 * ((s.after_ty / s.after_ly) / (s.before_ty / s.before_ly) - 1), 1), NULL)
                                                                            AS season_adjusted_pct
FROM ly
JOIN s ON s.category_id = ly.category_id
ORDER BY ly.category_id;

-- @name trading_day_check
-- Closed days (Christmas Day, Good Friday) don't fall evenly across the windows.
-- The same growth per trading day, as a sensitivity check on every headline:
-- trading days are the days the category sold anything in that window.
-- Expect: baby food +3.2% -> +3.8% and cat food +4.7% -> +5.8% (two closed days
--         after, one or none before); coffee and ice cream unchanged; sunscreen's
--         season-adjusted +4.6% -> +2.3%, because Good Friday fell in this year's
--         before-window and in last year's after-window. No verdict changes.
WITH ly AS (
  SELECT w.*,
         w.before_start - INTERVAL 52 WEEK AS ly_before_start,
         w.before_end   - INTERVAL 52 WEEK AS ly_before_end,
         w.after_start  - INTERVAL 52 WEEK AS ly_after_start,
         w.after_end    - INTERVAL 52 WEEK AS ly_after_end,
         (w.before_start - INTERVAL 52 WEEK) >= (SELECT MIN(date) FROM fact_performance) AS has_ly
  FROM v_review_window w
),
s AS (
  SELECT ly.category_id,
         SUM(IF(f.date BETWEEN ly.before_start    AND ly.before_end,    f.sales_amount, 0)) AS b_ty,
         SUM(IF(f.date BETWEEN ly.after_start     AND ly.after_end,     f.sales_amount, 0)) AS a_ty,
         SUM(IF(f.date BETWEEN ly.ly_before_start AND ly.ly_before_end, f.sales_amount, 0)) AS b_ly,
         SUM(IF(f.date BETWEEN ly.ly_after_start  AND ly.ly_after_end,  f.sales_amount, 0)) AS a_ly,
         COUNT(DISTINCT IF(f.date BETWEEN ly.before_start    AND ly.before_end,    f.date, NULL)) AS d_b_ty,
         COUNT(DISTINCT IF(f.date BETWEEN ly.after_start     AND ly.after_end,     f.date, NULL)) AS d_a_ty,
         COUNT(DISTINCT IF(f.date BETWEEN ly.ly_before_start AND ly.ly_before_end, f.date, NULL)) AS d_b_ly,
         COUNT(DISTINCT IF(f.date BETWEEN ly.ly_after_start  AND ly.ly_after_end,  f.date, NULL)) AS d_a_ly
  FROM ly
  JOIN dim_product p      ON p.category_id = ly.category_id
  JOIN fact_performance f ON f.product_id = p.product_id
                         AND f.date BETWEEN ly.ly_before_start AND ly.after_end
  GROUP BY ly.category_id
)
SELECT ly.category_name                                                   AS category,
       s.d_b_ty                                                           AS trading_days_before,
       s.d_a_ty                                                           AS trading_days_after,
       ROUND(100 * (s.a_ty / s.b_ty - 1), 1)                              AS growth_pct,
       ROUND(100 * ((s.a_ty / s.d_a_ty) / (s.b_ty / s.d_b_ty) - 1), 1)    AS growth_per_day_pct,
       IF(ly.has_ly, s.d_b_ly, NULL)                                      AS ly_trading_days_before,
       IF(ly.has_ly, s.d_a_ly, NULL)                                      AS ly_trading_days_after,
       IF(ly.has_ly, ROUND(100 * ((s.a_ty / s.a_ly) / (s.b_ty / s.b_ly) - 1), 1), NULL)
                                                                          AS season_adjusted_pct,
       IF(ly.has_ly, ROUND(100 * (((s.a_ty / s.d_a_ty) / (s.a_ly / s.d_a_ly))
                                / ((s.b_ty / s.d_b_ty) / (s.b_ly / s.d_b_ly)) - 1), 1), NULL)
                                                                          AS season_adjusted_per_day_pct
FROM ly
JOIN s ON s.category_id = ly.category_id
ORDER BY ly.category_id;

-- @name season_strength
-- How seasonal is each category? Peak month against trough month, on weekly
-- average sales, over the first 12 full months (Nov 2024 to Oct 2025).
-- Expect: baby food and cat food peak-to-trough about 1.07 (no season to remove);
--         coffee 1.15, a mild winter peak; ice cream 4.2 and sunscreen 3.9.
WITH m AS (
  SELECT p.category_id,
         f.date - INTERVAL (DAYOFMONTH(f.date) - 1) DAY  AS month_start,
         SUM(f.sales_amount) / COUNT(DISTINCT f.date) * 7 AS sales_wk
  FROM fact_performance f
  JOIN dim_product p ON p.product_id = f.product_id
  WHERE f.date BETWEEN '2024-11-01' AND '2025-10-31'
  GROUP BY p.category_id, month_start
)
SELECT c.category_name                                        AS category,
       ROUND(MAX(m.sales_wk) / MIN(m.sales_wk), 2)            AS peak_to_trough,
       DATE_FORMAT(MAX(IF(m.sales_wk = mx.hi, m.month_start, NULL)), '%b %Y') AS peak_month,
       DATE_FORMAT(MAX(IF(m.sales_wk = mx.lo, m.month_start, NULL)), '%b %Y') AS trough_month
FROM m
JOIN (SELECT category_id, MAX(sales_wk) AS hi, MIN(sales_wk) AS lo FROM m GROUP BY category_id) mx
  ON mx.category_id = m.category_id
JOIN dim_category c ON c.category_id = m.category_id
GROUP BY c.category_id, c.category_name
ORDER BY c.category_id;

-- @name seasonal_weekly_ty_ly
-- Weekly sales around the review against the same weeks a year earlier, for the
-- two seasonal categories. Weeks are 7-day blocks counted from the review date
-- (-13 to +12); last year's blocks start 364 days earlier, on the same weekday.
-- Expect: the two lines share one shape; in sunscreen this year's after-window
--         sits above last year's.
WITH w AS (
  SELECT category_id, review_date, weeks, before_start, after_end
  FROM v_review_window
  WHERE category_id IN ('C03', 'C05')
),
x AS (
  SELECT w.category_id, 'this year' AS yr,
         FLOOR(DATEDIFF(f.date, w.review_date) / 7) AS wk, f.sales_amount
  FROM w
  JOIN dim_product p      ON p.category_id = w.category_id
  JOIN fact_performance f ON f.product_id = p.product_id AND f.date BETWEEN w.before_start AND w.after_end
  UNION ALL
  SELECT w.category_id, 'last year',
         FLOOR(DATEDIFF(f.date, w.review_date - INTERVAL 52 WEEK) / 7), f.sales_amount
  FROM w
  JOIN dim_product p      ON p.category_id = w.category_id
  JOIN fact_performance f ON f.product_id = p.product_id
                         AND f.date BETWEEN w.before_start - INTERVAL 52 WEEK AND w.after_end - INTERVAL 52 WEEK
)
SELECT c.category_name AS category, x.wk,
       ROUND(SUM(IF(x.yr = 'this year', x.sales_amount, 0)), 2) AS this_year,
       ROUND(SUM(IF(x.yr = 'last year', x.sales_amount, 0)), 2) AS last_year
FROM x
JOIN dim_category c ON c.category_id = x.category_id
GROUP BY c.category_id, c.category_name, x.wk
ORDER BY c.category_id, x.wk;

-- @name seasonal_brand_yoy
-- The same season adjustment by brand, for the two categories that have it.
-- Expect: sunscreen: Shoreline gained 11.8% space and beat last year by 12.3%;
--         Beachday, which lost its Sport spray, fell 6.9% behind. Ice cream:
--         Frostline +8.9% on +35.5% space; Polar Scoop, which lost its
--         Neapolitan, -8.6%; Gelato Lane +6.9% despite losing 12.9% of its space.
WITH ly AS (
  SELECT w.*,
         w.before_start - INTERVAL 52 WEEK AS ly_before_start,
         w.before_end   - INTERVAL 52 WEEK AS ly_before_end,
         w.after_start  - INTERVAL 52 WEEK AS ly_after_start,
         w.after_end    - INTERVAL 52 WEEK AS ly_after_end
  FROM v_review_window w
  WHERE w.category_id IN ('C03', 'C05')
),
s AS (
  SELECT ly.category_id, p.brand,
         SUM(IF(f.date BETWEEN ly.before_start    AND ly.before_end,    f.sales_amount, 0)) AS before_ty,
         SUM(IF(f.date BETWEEN ly.after_start     AND ly.after_end,     f.sales_amount, 0)) AS after_ty,
         SUM(IF(f.date BETWEEN ly.ly_before_start AND ly.ly_before_end, f.sales_amount, 0)) AS before_ly,
         SUM(IF(f.date BETWEEN ly.ly_after_start  AND ly.ly_after_end,  f.sales_amount, 0)) AS after_ly
  FROM ly
  JOIN dim_product p      ON p.category_id = ly.category_id
  JOIN fact_performance f ON f.product_id = p.product_id
                         AND f.date BETWEEN ly.ly_before_start AND ly.after_end
  GROUP BY ly.category_id, p.brand
),
sp AS (
  SELECT b.category_id, p.brand, SUM(b.cm_before) AS cm_before, SUM(b.cm_after) AS cm_after
  FROM review_base b JOIN dim_product p ON p.product_id = b.product_id
  WHERE b.category_id IN ('C03', 'C05')
  GROUP BY b.category_id, p.brand
)
SELECT ly.category_name                                                 AS category,
       s.brand,
       ROUND(100 * (sp.cm_after / sp.cm_before - 1), 1)                 AS space_growth_pct,
       ROUND(100 * (s.after_ty / s.before_ty - 1), 1)                   AS growth_pct,
       ROUND(100 * (s.after_ly / s.before_ly - 1), 1)                   AS last_year_swing_pct,
       ROUND(100 * ((s.after_ty / s.after_ly) / (s.before_ty / s.before_ly) - 1), 1) AS season_adjusted_pct
FROM s
JOIN ly ON ly.category_id = s.category_id
JOIN sp ON sp.category_id = s.category_id AND sp.brand = s.brand
ORDER BY ly.category_id, season_adjusted_pct DESC;

-- @name weekly_category_sales
-- Weekly sales by category, Monday to Sunday, full weeks only (4 Nov 2024 to
-- 25 Oct 2026): the season in ice cream and sunscreen is visible at a glance.
-- Expect: 103 weeks x 5 categories.
SELECT f.date - INTERVAL WEEKDAY(f.date) DAY   AS week_start,
       c.category_name                         AS category,
       ROUND(SUM(f.sales_amount), 2)           AS sales
FROM fact_performance f
JOIN dim_product p  ON p.product_id = f.product_id
JOIN dim_category c ON c.category_id = p.category_id
WHERE f.date BETWEEN '2024-11-04' AND '2026-10-25'
GROUP BY week_start, c.category_name
ORDER BY week_start, c.category_name;

-- ---------------------------------------------------------------------
-- Cat food: why did Kitbury drop so much?
-- ---------------------------------------------------------------------

-- @name kitbury_weekly
-- Weekly cat food sales by brand and Kitbury's share, full Monday weeks.
-- Expect: Kitbury's share falls from about 25% (Nov 2024) to about 22% before
--         the review, and steps down to about 16% after it.
SELECT f.date - INTERVAL WEEKDAY(f.date) DAY                               AS week_start,
       ROUND(SUM(IF(p.brand = 'Kitbury',     f.sales_amount, 0)), 2)       AS kitbury,
       ROUND(SUM(IF(p.brand = 'Purr Royale', f.sales_amount, 0)), 2)       AS purr_royale,
       ROUND(SUM(IF(p.brand = 'Whiskerly',   f.sales_amount, 0)), 2)       AS whiskerly,
       ROUND(SUM(IF(p.brand = 'Meowtown',    f.sales_amount, 0)), 2)       AS meowtown,
       ROUND(100 * SUM(IF(p.brand = 'Kitbury', f.sales_amount, 0)) / SUM(f.sales_amount), 1) AS kitbury_share_pct
FROM fact_performance f
JOIN dim_product p ON p.product_id = f.product_id AND p.category_id = 'C02'
WHERE f.date BETWEEN '2024-11-04' AND '2026-10-25'
GROUP BY week_start
ORDER BY week_start;

-- @name catfood_brand_trend
-- Each brand's trend over the 52 weeks before the review (a straight line through
-- log weekly sales, so the slope is a steady % change), the after-window that
-- trend alone would give, and what actually happened.
--   trend_after_pct = exp(26 x weekly slope) - 1: the two windows' midpoints are
--   26 weeks apart. gap_vs_trend = (1 + actual growth) / (1 + trend_after) - 1.
-- Weeks are counted in 7-day blocks back from the review date (-52 to -1).
-- Expect: Kitbury -12.5% a year before the review; the trend alone gives -6.4%
--         over the window, actual -24.7%, so about a quarter of the fall was
--         already under way. Purr Royale (+12.7% a year) and Whiskerly (+8.9%)
--         were growing; Meowtown was falling (-8.3%).
WITH wk AS (
  SELECT p.brand,
         FLOOR(DATEDIFF(f.date, '2025-11-03') / 7) AS x,
         SUM(f.sales_amount)                       AS y
  FROM fact_performance f
  JOIN dim_product p ON p.product_id = f.product_id AND p.category_id = 'C02'
  WHERE f.date BETWEEN '2025-11-03' - INTERVAL 52 WEEK AND '2025-11-02'
  GROUP BY p.brand, x
),
fit AS (
  SELECT brand,
         (COUNT(*) * SUM(x * LN(y)) - SUM(x) * SUM(LN(y)))
       / (COUNT(*) * SUM(x * x)     - SUM(x) * SUM(x))   AS slope
  FROM wk
  GROUP BY brand
),
win AS (
  SELECT p.brand,
         SUM(b.sales_before) AS sales_before, SUM(b.sales_after) AS sales_after,
         SUM(b.cm_before)    AS cm_before,    SUM(b.cm_after)    AS cm_after
  FROM review_base b
  JOIN dim_product p ON p.product_id = b.product_id
  WHERE b.category_id = 'C02'
  GROUP BY p.brand
)
SELECT win.brand,
       ROUND(100 * (EXP(52 * fit.slope) - 1), 1)                                AS trend_per_year_pct,
       ROUND(100 * (win.cm_after / win.cm_before - 1), 1)                       AS space_growth_pct,
       ROUND(100 * (EXP(26 * fit.slope) - 1), 1)                                AS trend_after_pct,
       ROUND(100 * (win.sales_after / win.sales_before - 1), 1)                 AS sales_growth_pct,
       ROUND(100 * ((win.sales_after / win.sales_before) / EXP(26 * fit.slope) - 1), 1) AS gap_vs_trend_pct,
       ROUND(win.sales_before / 26, 0)                                          AS sales_wk_before,
       ROUND(win.sales_before / 26 * EXP(26 * fit.slope), 0)                    AS sales_wk_trend,
       ROUND(win.sales_after / 26, 0)                                           AS sales_wk_after
FROM win
JOIN fit ON fit.brand = win.brand
ORDER BY win.sales_before DESC;

-- @name catfood_store_groups
-- Cat food by store group: where Kitbury matters more, and where Purr Royale's
-- dry food is not ranged.
-- Expect: budget stores -0.2% against +6.7% in base and premium stores. Kitbury is
--         25.6% of budget-store sales before and falls 28.5% there (22.8% elsewhere);
--         budget stores range one Purr Royale product, not two (no Grain Free Dry).
WITH g AS (
  SELECT IF(s.store_group = 'budget', 'budget', 'base and premium') AS stores,
         p.brand,
         SUM(b.sales_before) AS sb, SUM(b.sales_after) AS sa,
         SUM(b.cm_before)    AS cb, SUM(b.cm_after)    AS ca,
         COUNT(DISTINCT IF(b.cm_before > 0, b.product_id, NULL)) AS products
  FROM review_base b
  JOIN dim_store s   ON s.store_id = b.store_id
  JOIN dim_product p ON p.product_id = b.product_id
  WHERE b.category_id = 'C02'
  GROUP BY stores, p.brand
)
SELECT stores, brand, products,
       ROUND(100 * sb / SUM(sb) OVER (PARTITION BY stores), 1) AS sales_share_before_pct,
       ROUND(100 * (ca / cb - 1), 1)                           AS space_growth_pct,
       ROUND(100 * (sa / sb - 1), 1)                           AS sales_growth_pct,
       ROUND(100 * (SUM(sa) OVER (PARTITION BY stores) / SUM(sb) OVER (PARTITION BY stores) - 1), 1)
                                                               AS stores_total_growth_pct
FROM g
ORDER BY stores DESC, sb DESC;

-- ---------------------------------------------------------------------
-- Baby food: which stores are behind the problem?
-- ---------------------------------------------------------------------

-- @name babyfood_store_timing
-- Each store against its own before-window weekly average, split into the first
-- 6 weeks after the review and weeks 7 to 26; all products and the gainers
-- (products that gained facings in that store: the two apple purees).
-- Expect: Toowoomba -11.0% then -11.4%, gainers down in both; Joondalup -8.1% in
--         the first 6 weeks then +4.9%; the other twelve +6.9% then +3.7%.
WITH x AS (
  SELECT f.store_id,
         CASE WHEN f.date <  '2025-10-06'                        THEN 'before'
              WHEN f.date <  '2025-10-06' + INTERVAL 6 WEEK      THEN 'weeks 1-6'
              ELSE 'weeks 7-26' END                              AS period,
         SUM(f.sales_amount)                                     AS sales,
         SUM(IF(rb.facings_after > rb.facings_before AND rb.facings_before > 0, f.sales_amount, 0)) AS gainers
  FROM fact_performance f
  JOIN dim_product p   ON p.product_id = f.product_id AND p.category_id = 'C01'
  JOIN review_base rb  ON rb.category_id = 'C01' AND rb.store_id = f.store_id AND rb.product_id = f.product_id
  WHERE f.date BETWEEN '2025-10-06' - INTERVAL 26 WEEK AND '2025-10-06' + INTERVAL 26 WEEK - INTERVAL 1 DAY
  GROUP BY f.store_id, period
),
w AS (
  SELECT CASE store_id WHEN '011' THEN 'Toowoomba' WHEN '012' THEN 'Joondalup'
                       WHEN '003' THEN 'Penrith'   ELSE 'Other 12 stores' END AS store,
         SUM(IF(period = 'before',     sales,   0)) / 26 AS all_before,
         SUM(IF(period = 'weeks 1-6',  sales,   0)) / 6  AS all_w1_6,
         SUM(IF(period = 'weeks 7-26', sales,   0)) / 20 AS all_w7_26,
         SUM(IF(period = 'before',     gainers, 0)) / 26 AS gain_before,
         SUM(IF(period = 'weeks 1-6',  gainers, 0)) / 6  AS gain_w1_6,
         SUM(IF(period = 'weeks 7-26', gainers, 0)) / 20 AS gain_w7_26
  FROM x
  GROUP BY store
)
SELECT store,
       ROUND(all_before, 0)                              AS sales_wk_before,
       ROUND(100 * (all_w1_6  / all_before - 1), 1)      AS weeks_1_6_pct,
       ROUND(100 * (all_w7_26 / all_before - 1), 1)      AS weeks_7_26_pct,
       ROUND(100 * (gain_w1_6  / gain_before - 1), 1)    AS gainers_weeks_1_6_pct,
       ROUND(100 * (gain_w7_26 / gain_before - 1), 1)    AS gainers_weeks_7_26_pct
FROM w
ORDER BY FIELD(store, 'Toowoomba', 'Joondalup', 'Penrith', 'Other 12 stores');

-- @name babyfood_store_weekly
-- Weekly baby food sales indexed to each group's own before-window weekly
-- average (100 = normal), weeks counted from the review date (-26 to +25).
-- Expect: Joondalup averages 92 in weeks 0-5 and 105 in weeks 6-25; Toowoomba
--         averages 89 throughout; the other 13 stores 107 then 103. Week 11 holds
--         Christmas Day, when every store is closed.
WITH x AS (
  SELECT FLOOR(DATEDIFF(f.date, '2025-10-06') / 7) AS wk,
         CASE f.store_id WHEN '011' THEN 'Toowoomba' WHEN '012' THEN 'Joondalup'
                         ELSE 'Other 13 stores' END AS store,
         SUM(f.sales_amount) AS sales
  FROM fact_performance f
  JOIN dim_product p ON p.product_id = f.product_id AND p.category_id = 'C01'
  WHERE f.date BETWEEN '2025-10-06' - INTERVAL 26 WEEK AND '2025-10-06' + INTERVAL 26 WEEK - INTERVAL 1 DAY
  GROUP BY wk, store
)
SELECT wk, store, ROUND(sales, 2) AS sales,
       ROUND(100 * sales / (SUM(IF(wk < 0, sales, 0)) OVER (PARTITION BY store) / 26), 1) AS index_vs_before
FROM x
ORDER BY store, wk;

-- @name babyfood_other_categories
-- Was Toowoomba weak in everything? Its non-seasonal categories over the same
-- 52 weeks, against the other budget stores and against all other stores.
-- Expect: coffee and cat food at Toowoomba move with the other budget stores,
--         so the baby food fall is specific to baby food, not a store-wide slump.
SELECT c.category_name AS category,
       ROUND(100 * (SUM(IF(f.store_id = '011' AND f.date >= '2025-10-06', f.sales_amount, 0))
                  / SUM(IF(f.store_id = '011' AND f.date <  '2025-10-06', f.sales_amount, 0)) - 1), 1) AS toowoomba_pct,
       ROUND(100 * (SUM(IF(s.store_group = 'budget' AND f.store_id <> '011' AND f.date >= '2025-10-06', f.sales_amount, 0))
                  / SUM(IF(s.store_group = 'budget' AND f.store_id <> '011' AND f.date <  '2025-10-06', f.sales_amount, 0)) - 1), 1) AS other_budget_pct,
       ROUND(100 * (SUM(IF(f.store_id <> '011' AND f.date >= '2025-10-06', f.sales_amount, 0))
                  / SUM(IF(f.store_id <> '011' AND f.date <  '2025-10-06', f.sales_amount, 0)) - 1), 1) AS all_other_pct
FROM fact_performance f
JOIN dim_product p  ON p.product_id = f.product_id
JOIN dim_category c ON c.category_id = p.category_id
JOIN dim_store s    ON s.store_id = f.store_id
WHERE f.date BETWEEN '2025-10-06' - INTERVAL 26 WEEK AND '2025-10-06' + INTERVAL 26 WEEK - INTERVAL 1 DAY
  AND p.category_id IN ('C01', 'C02', 'C04')
GROUP BY c.category_id, c.category_name
ORDER BY c.category_id;

-- ---------------------------------------------------------------------
-- Coffee: the removed capsules kept selling
-- ---------------------------------------------------------------------

-- @name coffee_leftover_weekly
-- Weekly sales of the removed Crema Lane Capsules 10pk (P0039) and of the rest of
-- coffee, weeks counted from the review date (-26 to +25).
-- Expect: P0039 sells close to its normal ~$1,700 a week for two weeks after the
--         review, about half by week 4, and its last sale is on 3 December (week 21).
SELECT FLOOR(DATEDIFF(f.date, '2025-07-07') / 7)                           AS wk,
       MIN(f.date)                                                         AS week_from,
       ROUND(SUM(IF(f.product_id = 'P0039', f.sales_amount, 0)), 2)        AS removed_capsules,
       ROUND(SUM(IF(f.product_id <> 'P0039', f.sales_amount, 0)), 2)       AS rest_of_coffee,
       COUNT(DISTINCT IF(f.product_id = 'P0039', f.store_id, NULL))        AS stores_selling_capsules
FROM fact_performance f
JOIN dim_product p ON p.product_id = f.product_id AND p.category_id = 'C04'
WHERE f.date BETWEEN '2025-07-07' - INTERVAL 26 WEEK AND '2025-07-07' + INTERVAL 26 WEEK - INTERVAL 1 DAY
GROUP BY wk
ORDER BY wk;

-- @name coffee_recapture
-- How much of the removed product's sales the products that stayed picked up,
-- and what the category looks like without the leftover stock.
-- Expect: the capsules sold $1,665 a week before; the continuing range gained $989
--         a week (59% recaptured). Without leftover stock the after-window runs
--         3.8% below the before-window.
WITH t AS (
  SELECT SUM(IF(range_change = 'removed',    sales_before, 0)) / 26 AS removed_wk_before,
         SUM(IF(range_change = 'removed',    sales_after,  0)) / 26 AS removed_wk_after,
         SUM(IF(range_change = 'continuing', sales_before, 0)) / 26 AS cont_wk_before,
         SUM(IF(range_change = 'continuing', sales_after,  0)) / 26 AS cont_wk_after,
         SUM(sales_before) / 26                                     AS all_wk_before,
         SUM(sales_after)  / 26                                     AS all_wk_after
  FROM review_base
  WHERE category_id = 'C04'
)
SELECT ROUND(removed_wk_before, 0)                                    AS removed_wk_before,
       ROUND(removed_wk_after, 0)                                     AS removed_wk_after_leftover,
       ROUND(cont_wk_after - cont_wk_before, 0)                       AS continuing_gain_wk,
       ROUND(100 * (cont_wk_after - cont_wk_before) / removed_wk_before, 1) AS recaptured_pct,
       ROUND(100 * (all_wk_after / all_wk_before - 1), 1)             AS growth_all_pct,
       ROUND(100 * (cont_wk_after / all_wk_before - 1), 1)            AS growth_without_leftover_pct
FROM t;

-- @name coffee_same_weeks
-- A check that needs no assumption: the first half of 2026, when the leftover
-- stock was gone and no other coffee review had happened yet (next one: 17 Aug
-- 2026), against the same weeks of 2025, which are the before-window.
-- Expect: coffee -4.4% on the same weeks a year earlier; the products that stayed
--         +5.4%; so the category ran about 4% smaller without the capsules.
SELECT ROUND(100 * (SUM(IF(f.date BETWEEN '2026-01-05' AND '2026-07-05', f.sales_amount, 0))
                  / SUM(IF(f.date BETWEEN '2025-01-06' AND '2025-07-06', f.sales_amount, 0)) - 1), 1) AS coffee_pct,
       ROUND(100 * (SUM(IF(f.product_id <> 'P0039' AND f.date BETWEEN '2026-01-05' AND '2026-07-05', f.sales_amount, 0))
                  / SUM(IF(f.product_id <> 'P0039' AND f.date BETWEEN '2025-01-06' AND '2025-07-06', f.sales_amount, 0)) - 1), 1) AS continuing_pct,
       ROUND(SUM(IF(f.product_id = 'P0039' AND f.date BETWEEN '2026-01-05' AND '2026-07-05', f.sales_amount, 0)), 2) AS capsules_sales_2026
FROM fact_performance f
JOIN dim_product p ON p.product_id = f.product_id AND p.category_id = 'C04'
WHERE f.date BETWEEN '2025-01-06' AND '2026-07-05';
