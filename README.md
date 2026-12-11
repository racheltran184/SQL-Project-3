# Range Review: Did the Shelf-Space Reviews Work?

[![Case Study](https://img.shields.io/badge/Case_Study-Read_the_page-111111?style=for-the-badge)](https://racheltran184.github.io/SQL-Project-3/)

[![MySQL 8](https://img.shields.io/badge/MySQL-8-4479A1?style=for-the-badge&logo=mysql&logoColor=white)](#how-to-run) [![Python](https://img.shields.io/badge/Python-pandas_·_PyMySQL_·_matplotlib-3776AB?style=for-the-badge&logo=python&logoColor=white)](#how-to-run)

**Three of five reviews worked, and a raw before-and-after reads two of them backwards.** An Australian supermarket re-cut the shelf in five categories. I built the database in MySQL and wrote the SQL behind a before-and-after review of each one: space, sales and units by category, brand, product and store. Then I tested every headline against the things that bend it: the season, a removed product's leftover stock, stores that didn't change their shelves, and a brand that was falling before anyone touched it.

![Sales growth after each review: the raw before-and-after in grey, the growth once the season or leftover stock is taken out in black. Baby food +3.2%, cat food +4.7%, ice cream +43.0% to 0.0%, coffee −0.9% to −3.8%, sunscreen −52.5% to +4.6%](images/range-review.png)

---

## Overview

Over a year, the business ran range reviews in five categories. Each review moved shelf space between products: some got more, some less, and one product in each category was removed. The Head of Category wants a before-and-after review of each before the next round is planned: **what changed in space, sales and units, and where the problems are**. The [case study](https://racheltran184.github.io/SQL-Project-3/) answers in that order.

| Item | Detail |
|---|---|
| **Audience** | The Head of Category and category managers of a supermarket's Range & Space team |
| **Data** | 350,598 daily sales rows and 14,600 monthly shelf-space rows, 1 November 2024 to 31 October 2026 |
| **Scope** | 15 stores in six states, 5 categories, 50 products; five reviews, each with its own 13- or 26-week comparison period |
| **Method** | Before-and-after windows per category; space from monthly snapshots; three readings of each removed product; growth against the same weeks last year where the season matters; every headline recomputed in pandas |
| **Stack** | MySQL 8 (CTEs, window functions, generated columns, CHECK constraints, `LOAD DATA`); Python: pandas, PyMySQL, matplotlib |
| **Project** | Personal project on synthetic sample data: every brand, product and store is made up |

### Headline numbers

| Figure | What it means |
|---:|---|
| **0.0%** | Ice cream's gain from its review once the season is taken out. The raw comparison says +43.0%; the same weeks last year, with no review, rose 42.9% |
| **+4.6%** | Sunscreen against the same weeks last year. The raw comparison says −52.5%; last year's same weeks fell 54.6% |
| **−3.8%** | Coffee once the removed capsules' leftover stock is gone. The raw comparison says −0.9% |
| **−12.5%** | Kitbury's yearly sales trend before the cat food review cut its space by a third |
| **−11.3%** | Toowoomba's baby food sales: the one store where the products given more space sold less |
| **0%** | Category space growth in every review: a review only moves shelf between products |

### What made the data tricky

- **A fixed shelf.** Category space never changes in a store, so category-level space growth is 0% by design. What a review changes is how much shelf moves between products: 10.6% to 19.0% here.
- **The season.** Ice cream and sunscreen use 13-week windows that cross a season, so the window after a review is bound to look very different from the one before.
- **Leftover stock.** Removed products kept selling after they left the plan. The coffee capsules sold for five months.
- **Snapshot timing.** The space snapshot for a review month already shows the new plan, even for the days before the review date.
- **Plan isn't shelf.** The space table shows the plan in every store. It can't show whether a store set the plan up.

---

## Twelve checks before any number

| Check | What it found | How the analysis handles it |
|---|---|---|
| Line endings | Every CSV ends its lines with CRLF. The last column carried a hidden `\r`, the CHECK constraints rejected every store and product row, and `LOAD DATA LOCAL` reported it as warnings, not errors | The load trims the carriage return and ends with a row count |
| Returns | 1,674 rows (0.48%) have negative units and sales: −$20,017 in all | Kept: net sales is the measure |
| Closed days | Christmas Day and Good Friday, both years: no sales in any store. Baby food's and cat food's after-windows hold two each; Good Friday sits in sunscreen's before-window this year and in its after-window last year | Totals, as agreed; growth per trading day alongside (`trading_day_check`) |
| Unrounded sales | 347,181 rows (99%) carry fractions of a cent | Rounded only at the end; rounding rows first would add $18.51 |
| Fixed shelf | Product space adds up to category space in all 1,800 store-months, and no store's category space ever changes | Space moved between products reported instead of category space growth |
| When space moves | 1,697 changes in product space, every one in a review month | Space before = the month before the review month |
| Review-month snapshot | The review month already shows the new plan: removed products still sold on the days before the review with no space row (coffee: 6 days, $1,541) | Space after = the review month; space before never read from it |
| Sales without space | 2,093 rows ($18,720), all from the five removed products; the coffee capsules $15,026, selling until 3 December 2025 | Each category read three ways; an inner join to space would drop them without warning |
| Ranging | Budget stores carry 7 or 8 products a category, base and premium stores 9 | Stores compared within store group as well as overall |
| Product table ahead of facts | P0030 Gelato Lane Hazelnut (status `new`) has no sales and no space | Status not read as "on sale" |
| Facings against centimetres | With the same facings, a product's space still moves −9.6% to +8.7% at a review, as products are re-fitted into a fixed shelf | Gained or lost space read from facings, not from a cm threshold |
| Status history | `dim_product.status` holds only the November 2026 value | Removed products read from space (on a shelf before, none after): the same five products |

*Query: `audit_returns`, `audit_closed_days`, `audit_decimals`, `audit_space_adds_up`, `audit_space_changes`, `audit_review_month_snapshot`, `audit_sales_without_space`, `audit_ranging`, `audit_products_without_rows`, `audit_facings_vs_space` in [`sql/02_checks.sql`](sql/02_checks.sql); `check_removed_vs_status` in [`sql/03_before_after.sql`](sql/03_before_after.sql)*

---

## Method

| Stage | What it does |
|---|---|
| 1. Windows | Each category's comparison period in weeks: before runs to the day before the review, after starts on the review date. Equal lengths, so growth is the same on totals or weekly averages |
| 2. One table | `review_base` holds, per review × store × product: sales and units in each window, sales that had a space row that month, and space and facings before and after. Every result reads from it |
| 3. Levels | Category, then brand, product and store; then store group, state and price group |
| 4. Removed products | Three readings: all products (the true result), the continuing range (like for like), and on plan only (what an inner join returns) |
| 5. Season | Each window against the same weeks 52 weeks earlier, where the data reaches back that far: ice cream and sunscreen |
| 6. Second route | The notebook recomputes 130 headline figures in pandas straight from the CSVs; all match the SQL within rounding |

```sql
-- One row per review x store x product (sql/03_before_after.sql, setup_review_base)
SELECT category_id, store_id, product_id,
       CASE WHEN SUM(SUM(cm_before)) OVER w > 0 AND SUM(SUM(cm_after)) OVER w = 0
            THEN 'removed' ELSE 'continuing' END,        -- from space, not dim_product.status
       SUM(sales_before), SUM(sales_after), ...
FROM (  -- sales rows in either window, flagged if a space row exists that month
        SELECT ... IF(f.date < w.review_date, f.sales_amount, 0) AS sales_before, ...
        FROM v_review_window w JOIN dim_product p ... JOIN fact_performance f ...
        LEFT JOIN dim_product_space ps ON ... AND ps.snapshot_month = <first day of f.date's month>
        UNION ALL
        -- space rows: the month before the review month, and the review month
        SELECT ... FROM v_review_window w JOIN dim_product_space ps ...
     ) x
GROUP BY category_id, store_id, product_id
WINDOW w AS (PARTITION BY category_id, product_id);
```

Season-adjusted growth = (after ÷ the same weeks last year) ÷ (before ÷ the same weeks last year) − 1: how much better or worse the after-window did against last year than the before-window did.

---

## Question 1: what changed?

| Category | New space live | Weeks | Sales a week, before → after | Sales | Units | Space | Space moved | Continuing range | After the season or leftover stock | Verdict |
|---|---|---:|---:|---:|---:|---:|---:|---:|---:|---|
| Baby food | 6 Oct 2025 | 26 | $5,839 → $6,028 | **+3.2%** | +0.5% | 0.0% | 10.6% | +7.8% | (no season) | **Worked** |
| Cat food | 3 Nov 2025 | 26 | $16,421 → $17,186 | **+4.7%** | −1.7% | 0.0% | 19.0% | +8.5% | (no season) | **Worked** |
| Ice cream | 1 Aug 2026 | 13 | $5,953 → $8,511 | +43.0% | +42.3% | 0.0% | 17.6% | +52.9% | **0.0%** | **No effect** |
| Coffee | 7 Jul 2025 | 26 | $17,874 → $17,717 | −0.9% | −5.8% | 0.0% | 17.2% | +6.1% | **−3.8%** | **Cost sales** |
| Sunscreen | 6 Apr 2026 | 13 | $17,364 → $8,254 | −52.5% | −52.8% | 0.0% | 11.6% | −50.4% | **+4.6%** | **Worked** |

*Sales are net of returns, in AUD excluding GST. Space is the sum of product shelf space in all 15 stores (5,090 cm for baby food, 8,470 cm for cat food, 6,700 cm for ice cream, 6,790 cm for coffee, 3,330 cm for sunscreen). Space moved is the share of that shelf that changed hands. Per trading day, sunscreen's season-adjusted figure is +2.3%, because Good Friday moved between windows; no verdict changes. Query: `category_results`, `category_methods`, `seasonality_yoy`, `trading_day_check`, `coffee_recapture`*

Brand, product and store results are in [`results/`](results/) and in the case study's detail tables (`brand_results`, `product_results`, `store_results`, `cohort_results`).

---

## Question 2: where are the problems?

### 1. Cat food: Kitbury was falling before its space was cut
Kitbury lost **31.6% of its space** and **24.7% of its sales**, but it was already shrinking: a straight-line trend through its weekly sales over the year before the review gives **−12.5% a year**, so about a quarter of the drop (−6.4%) was under way anyway. Its share of cat food sales slid from about 25% to 22% before the review touched it. Even **Kitbury Senior, already at one facing per store and left there, fell 19.0%**. The space went to the two brands that were growing: Purr Royale (+12.7% a year before; space +47.2%, sales +26.7%) and Whiskerly (+8.9% a year; space +26.8%, sales +15.1%). The category grew **4.7% on the same shelf**. Meowtown's −19.7% is its removed Cat Treats; Meowtown Kitten Dry grew 11.2%.

*Query: `brand_results`, `product_results`, `catfood_brand_trend`, `kitbury_weekly`*

### 2. Baby food: two stores didn't get the gain
The plan moved space to the two apple purees (Sproutly +30.3%, Tiny Spoon +19.0%), and over the half-year they grew 6.5% to 18.9% in 14 of the 15 stores. **Toowoomba (QLD, budget) fell 11.3%**, the only store where the products given more space sold less (−5.5%), from the first week and for the whole half-year. Its cat food and coffee moved with the other budget stores over the same weeks, so this is baby food, not a store-wide slump. **Joondalup (WA, budget)** looks fine over 26 weeks (+1.9%), but it ran **8.1% below normal for the first six weeks** and 4.9% above after that: the pattern of a reset set up late. Penrith's flat result (−0.2%) has a different cause: the removed Sweet Potato Mash was 7.7% of its baby food sales, the most of any store, and its continuing range grew 7.5%, like everyone else's.

*Query: `store_results`, `babyfood_store_timing`, `babyfood_store_weekly`, `babyfood_other_categories`*

### 3. Coffee: the removed capsules kept selling for five months
Crema Lane Capsules 10pk were **9.3% of coffee sales** ($1,665 a week). After their removal they sold at close to the old rate for two weeks, about half by week four, and the last sale was on 3 December 2025. That leftover stock is why the raw −0.9% flatters the review. The products that stayed gained $989 a week, so **59% of the capsules' sales were recaptured**, most of it by the two products given the most extra shelf: Morning Ritual Instant 200g (+$405 a week) and Morning Ritual Capsules 20pk (+$361). Without the leftover stock the after-window is **3.8% below** the before-window, and the first half of 2026 ran **4.4% below the same weeks of 2025**. Read three ways, coffee is −0.9% (all products), +6.1% (continuing range) or −3.5% (an inner join to space, which drops the leftover sales without saying so).

*Query: `category_methods`, `coffee_leftover_weekly`, `coffee_recapture`, `coffee_same_weeks`*

### 4. Ice cream and sunscreen: the season, not the review
Ice cream peaks at 4.2 times its trough month and sunscreen at 3.9 times; baby food and cat food at 1.07. Ice cream's windows run from May–July, its low point, into August–October as the weather warms, so +43.0% was coming anyway: **last year's same weeks rose 42.9%**. Sunscreen's run from January–April into April–July as summer ends, and **last year's same weeks fell 54.6%**. Against last year, ice cream's review did nothing measurable (0.0%) and sunscreen's helped (+4.6%; +2.3% per trading day). Inside sunscreen, Shoreline, which gained 11.8% of space, beat last year by 12.3%; Beachday, which lost its Sport spray, fell 6.9% behind.

*Query: `season_strength`, `seasonality_yoy`, `seasonal_weekly_ty_ly`, `seasonal_brand_yoy`, `trading_day_check`*

### 5. Budget stores gained least from the cat food review
Budget stores were flat in cat food (**−0.2%**) while base and premium stores grew **6.7%**. Kitbury is a bigger part of their cat food (25.6% of sales, against 21.2%) and fell harder there (−28.5% against −22.8%), and budget stores range one Purr Royale product, not two. The same split shows in baby food (−0.4% against +4.3% and +5.1%), where Toowoomba and the removed value product weigh on it.

*Query: `cohort_results`, `catfood_store_groups`*

---

## Five questions, answered

| Question | Answer and evidence |
|---|---|
| **Did each review work?** | Baby food yes (+3.2%; +7.8% for the products that stayed). Cat food yes (+4.7%). Ice cream: no measurable effect (0.0% against last year). Coffee no (−3.8% once the leftover stock ran out; −4.4% on the same weeks a year later). Sunscreen yes (+4.6% against last year, +2.3% per trading day) |
| **Why did Kitbury drop so much?** | Two things at once: it was shrinking 12.5% a year, and the review cut its space 31.6%. The senior SKU kept its single facing and still fell 19%. The space went to two growing brands, and the category grew 4.7% |
| **Which store first, and what to ask?** | Toowoomba. Was the 6 October baby food plan set up, and on what date? Do the two apple purees have the facings the plan gave them? Is there a photo of the bay today? Then Joondalup: what date was the plan set, and what held it up? |
| **Which number needs care?** | Ice cream's +43.0% and sunscreen's −52.5% (the season); coffee's −0.9% (leftover stock flatters it); category space growth (0% by design); Joondalup's +1.9% (it hides a six-week dip) |
| **What would I change next time?** | Agree the yardstick before go-live: last year's same weeks for seasonal categories, and a few matched stores held on the old plan. Confirm every store set the plan in its first week. Run removed stock down before go-live. Check each brand's trend before cutting its space |

---

## Actions

| # | Owner | Action | Why | Track |
|---|---|---|---|---|
| 01 | Store operations | Call Toowoomba first: confirm whether the 6 October baby food plan was set, with a date and a photo; if not, set it this week | −11.3%; the products given more space sold 5.5% less | The two apple purees' weekly sales against other budget stores |
| 02 | Store operations | Ask Joondalup what delayed its reset, and add a store sign-off date to every planogram | −8.1% in the six weeks after go-live, +4.9% after | Days from go-live to store sign-off |
| 03 | Cat food manager | Keep the new plan; set Kitbury's next space on its trend, and share the trend with the supplier | Category +4.7% on the same shelf; Kitbury −12.5% a year before any cut | Kitbury's share of sales against its share of space |
| 04 | Cat food manager | Plan budget stores as their own cluster at the next cat food review | Budget −0.2% against +6.7%; Kitbury 25.6% of their sales; one Purr Royale line ranged | Cat food growth by store group |
| 05 | Coffee manager | Check why the capsules were removed; if not for margin or supply, trial a capsule pack in a few stores against matched stores | 41% of their $1,665 a week was not recaptured: coffee −3.8% | Capsule sales and coffee growth in trial stores |
| 06 | Supply & inventory | Plan the run-down of every removed product before go-live: sell through, mark down or move | Capsules sold $15,026 off-plan for five months | Weeks from removal to zero stock |
| 07 | Range & space analytics | Report seasonal categories against last year's same weeks, with a per-trading-day check | Ice cream +43.0% raw is 0.0%; sunscreen −52.5% raw is +4.6% | Every review report shows both |
| 08 | Range & space analytics | Hold a few matched stores on the old plan, so categories without last year's data get a fair comparison | Baby food, cat food and coffee had no year-earlier weeks to compare with | Reviews with a control group |
| 09 | Data | Keep product status history and a store sign-off date per planogram | Status holds November 2026 only; the space table shows the plan, not the shelf | Planograms with a sign-off date |

---

## Repository

| File | What it is |
|---|---|
| `sql/01_create_and_load.sql` | Creates `range_review`: six tables with keys and CHECK constraints, then loads the CSVs |
| `sql/02_checks.sql` | The checks before any number, one `-- @name` block each |
| `sql/03_before_after.sql` | The review windows, the `review_base` table, and results at category, brand, product, store and cohort level |
| `sql/04_deep_dives.sql` | Season, Kitbury, the baby food stores and the coffee capsules |
| `run_sql.py` | Runs every `-- @name` block and saves each result to `results/<block>.csv` |
| `range_review_analysis.ipynb` | Runs the SQL, recomputes 130 figures in pandas, builds the scorecard, writes the page's figures and the README chart |
| `results/` | One CSV per SQL block |
| `case_study_figures.json` | Every number behind the case study's charts, written by the notebook |
| `index.html` | The case study page, served at [racheltran184.github.io/SQL-Project-3](https://racheltran184.github.io/SQL-Project-3/) |
| `working_notes.md` | Questions, data checks, decisions, hypotheses and findings, kept while working |
| `data/` | The six tables as CSV (sample data) |

## How to run

1. In MySQL 8, from the repository root: `mysql --local-infile=1 -u <user> -p < sql/01_create_and_load.sql`. It creates `range_review`, loads the six CSVs and ends with a row count: 15, 5, 50, 16, 14,600 and 350,598. (In MySQL Workbench, allow `LOCAL INFILE` on the connection and use full paths.)
2. Install `pandas`, `numpy`, `pymysql` and `matplotlib` (`pip install -r requirements.txt`).
3. Set `MYSQL_USER` and `MYSQL_PASSWORD` (and `MYSQL_HOST` or `MYSQL_PORT` if not local), then run `python run_sql.py` for every block, or `python run_sql.py kitbury_weekly` for one. The full run takes about 15 seconds.
4. Open `range_review_analysis.ipynb` and run all cells to repeat the checks, the pandas cross-check, the page's figures and the chart.

## Data and privacy

Synthetic sample data: every brand, product, store and sale is made up, and any match with a real company is a coincidence. Sales are net of returns, in AUD excluding GST. Profit, margin and cost are not in the data, so a review that cost sales may still have been the right call on margin. Patterns are associations in historical sales, and the recommendations are illustrative.
