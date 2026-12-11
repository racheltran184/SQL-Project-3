# Working Notes: Range Review

Kept while working, not written up at the end. Every number here comes from a named SQL block (`sql/02_checks.sql`, `sql/03_before_after.sql`, `sql/04_deep_dives.sql`) and is saved in `results/<block>.csv`.

## 1. The request in my own words

Five categories had a range review in the last year: shelf space moved between products and one product in each was removed. For each review, the Head of Category wants to know **whether the new shelf sells more than the old one**, at category level first and then by brand, product and store, and **where it went wrong**: which brands or products, which stores, why, and what to do about it.

The decision my answer feeds: which reviews to repeat as they are, which stores and suppliers to talk to now, and how to set up and measure the next round.

## 2. Questions for the stakeholder

| # | Question | Why it matters | Answer or assumption |
|---|---|---|---|
| 1 | Which comparison period does each category use? | The window length and the season change the growth | `dim_category.category_period`: 26 weeks for baby food, cat food and coffee; 13 for ice cream and sunscreen |
| 2 | Totals or weekly averages? | Readers compare categories with different windows | The windows before and after are the same length, so growth is identical; tables show weekly averages |
| 3 | Should a removed product's sales after its removal count? | It moves coffee from −0.9% to +6.1% | Headline counts every sale (what the category sold); the continuing range and on-plan readings sit beside it |
| 4 | Does anyone expect space growth at category level? | Category space is fixed per store | No: a review only moves space, so I report the share of shelf that changed hands |
| 5 | Is there a control group, or last year's data, for every window? | Seasonal categories need a baseline | Only ice cream and sunscreen have last year's weeks in the data; no control stores were held back |
| 6 | Do we know whether, and when, each store set up the plan? | The space table shows the plan, not the shelf | Not in the data: Toowoomba and Joondalup need a call |
| 7 | Why was each product removed: margin, supplier, duplication? | A sales loss can be the right trade on margin | Not in the data, and margin is out of scope |
| 8 | Are returns netted in `sales_amount`? | 0.5% of rows are negative | Yes: net sales, returns kept |

## 3. Data checks

| Check | Result | Action |
|---|---|---|
| Row counts after load | 15, 5, 50, 16, 14,600 and 350,598: but only after fixing the load. Every CSV ends lines with CRLF, the CHECK constraints rejected every store and product row, and `LOAD DATA LOCAL` only warned | Trim `\r` from the last column on load; the load script ends with a row count |
| Date range of each table | Sales 1 Nov 2024 to 31 Oct 2026; space snapshots Nov 2024 to Oct 2026 (24 months) | Two years: group by year-month, never by month name |
| Returns | 1,674 rows (0.48%) negative, −$20,017 in all; signs of units and sales always agree | Keep: net sales |
| Days without rows | 4 calendar days with no sales anywhere: Christmas Day and Good Friday in 2024–25 and 2025–26 | Totals as agreed; per-trading-day growth as a check (`trading_day_check`) |
| Unrounded sales | 347,181 rows (99%) finer than a cent | Round only results; rounding rows first adds $18.51 over two years |
| Product space adds up to category space | 0 of 1,800 store-months off; category space never changes in any of the 75 store-category pairs | Category space growth is 0% by design: report space moved |
| When space changes | 1,697 changes, all in review months | Space before = the month before the review month |
| Review-month snapshot | Already shows the new plan: 4 removed products sold on the days before their review with no space row (coffee: 6 days, $1,541) | Never take "space before" from the review month |
| Sales with no space row | 2,093 rows ($18,720), all removed products; coffee capsules $15,026, last sale 3 Dec 2025 | Read each category three ways; don't inner join sales to space |
| Ranging | Budget stores carry 7–8 products a category, base and premium 9 | Compare stores within store group too |
| Products with no rows | P0030 Gelato Lane Hazelnut (status `new`): no sales, no space | Don't read `new` as "on sale" |
| Facings against cm | Same facings: −9.6% to +8.7% cm at a review; more facings: +8.5% or more | Call gained or lost space from facings |
| Status against space | `status` is November 2026 only; removed-from-space gives the same five products | Read removals from space |

## 4. Decisions and assumptions

| # | Decision | Why | Effect on the result |
|---|---|---|---|
| 1 | Before = the category's weeks up to the day before the review; after = the same number of weeks from the review date | The agreed period, two windows of equal length | Growth is the same on totals or weekly averages |
| 2 | Space before = the snapshot for the month before the review month; after = the review month | The review-month snapshot already shows the new plan | Space before is the shelf that was really there |
| 3 | Keep returns | The measure is net sales | −$20,017 over two years, 0.3% of sales |
| 4 | Round only the final figures | Rows carry four decimals | Avoids an $18.51 drift |
| 5 | Read removed products from space, not `status` | `status` has no history | Same five products, one per category |
| 6 | Headline growth counts every sale, including leftover stock | It is what the category sold | Coffee −0.9%; continuing range (+6.1%) and on plan (−3.5%) shown beside it |
| 7 | Judge coffee without the leftover stock | It ran out after five months, so it says nothing about the new shelf | −3.8%; checked against the same weeks a year later: −4.4% |
| 8 | Judge ice cream and sunscreen against the same weeks 52 weeks earlier | Their windows cross a season | Ice cream 0.0%, sunscreen +4.6% |
| 9 | Growth on totals; per trading day only as a check | The agreed method; closed days fall unevenly | Baby food +3.2% → +3.8%, cat food +4.7% → +5.8%, sunscreen +4.6% → +2.3%; no verdict changes |
| 10 | "Gained" or "lost" space means more or fewer facings | Re-fitting moves cm by up to ±10% with the same facings | A clean list of the products the plan meant to grow |
| 11 | Kitbury's trend: a straight line through log weekly sales over the 52 weeks before the review | A steady % change, robust to the week-to-week noise | −12.5% a year |

## 5. Hypotheses

| # | Hypothesis | How I tested it | Result |
|---|---|---|---|
| 1 | Ice cream's review lifted sales 43% | Same weeks last year (`seasonality_yoy`) | **False**: last year's same weeks rose 42.9%; the review added 0.0% |
| 2 | Sunscreen's review failed | Same weeks last year | **False**: +4.6% better than last year's swing (+2.3% per trading day) |
| 3 | Kitbury fell because it lost space | Its trend before the review; the SKU that kept its facings (`catfood_brand_trend`, `product_results`) | **Partly**: −12.5% a year before any cut; Kitbury Senior fell 19.0% with its facing unchanged |
| 4 | The whole Toowoomba store is weak | Its non-seasonal categories in the same weeks (`babyfood_other_categories`) | **False**: cat food −1.1% and coffee −11.2%, in line with the other budget stores (+0.1%, −10.4%) |
| 5 | Toowoomba never set up the baby food plan | The products given more space, week by week (`babyfood_store_timing`) | **Not sure**: they fell 2.1% in weeks 1–6 and 6.6% in weeks 7–26 while growing 11–12% elsewhere. Needs a store check |
| 6 | Joondalup set up the plan late | First six weeks against the rest (`babyfood_store_timing`) | **Likely**: −8.1% for six weeks, then +4.9%. Needs the sign-off date |
| 7 | Penrith has an execution problem | Its gainers; the removed product's share (`store_results`) | **False**: gainers +14.2%, continuing range +7.5%; the removed SKU was 7.7% of its sales, the most of any store |
| 8 | Coffee lost sales because the capsules went | Recapture; same weeks a year later (`coffee_recapture`, `coffee_same_weeks`) | **True**: 59% recaptured; −3.8% without leftover stock, −4.4% a year later |
| 9 | Budget stores responded less to the cat food review | Store groups and brand mix (`catfood_store_groups`) | **True**: −0.2% against +6.7%; more Kitbury, one Purr Royale line |

## 6. Findings

| # | Finding (with the number) | So what? | Query / file |
|---|---|---|---|
| 1 | Category space growth is 0% in every review; 10.6% to 19.0% of shelf changed hands | Judge reviews on sales from the same shelf | `category_results` |
| 2 | Baby food +3.2% (+7.8% for products that stayed); cat food +4.7% (+8.5%) | Both reviews worked | `category_results`, `category_methods` |
| 3 | Ice cream +43.0% raw, 0.0% against last year | The review changed nothing measurable | `seasonality_yoy` |
| 4 | Sunscreen −52.5% raw, +4.6% against last year (+2.3% per trading day) | The review helped a little | `seasonality_yoy`, `trading_day_check` |
| 5 | Coffee −0.9% raw; −3.8% without leftover stock; −4.4% on the same weeks a year later; 59% of the capsules' sales recaptured | The capsule removal cost sales | `coffee_recapture`, `coffee_same_weeks` |
| 6 | Kitbury space −31.6%, sales −24.7%; trend −12.5% a year; Kitbury Senior −19.0% with its facing unchanged | Most of the drop came with the cut, but the brand was already weak | `catfood_brand_trend` |
| 7 | Toowoomba baby food −11.3%; its gainers −5.5% | First store to call | `store_results`, `babyfood_store_timing` |
| 8 | Joondalup −8.1% for six weeks, then +4.9% | Find out what delayed the reset | `babyfood_store_timing` |
| 9 | Budget stores −0.2% in cat food against +6.7% elsewhere | Plan budget stores as their own cluster | `catfood_store_groups`, `cohort_results` |

## 7. Recommendations

1. **Store operations:** call Toowoomba first, then Joondalup: was the baby food plan set, on what date, and does the shelf match it today?
2. **Cat food manager:** keep the new plan; set Kitbury's next space on its trend and share that trend with the supplier; plan budget stores as their own cluster.
3. **Coffee manager:** check why the capsules were removed; if it wasn't margin or supply, trial a capsule pack in a few stores against matched stores.
4. **Supply and inventory:** plan the run-down of every removed product before go-live.
5. **Range & space analytics:** report seasonal categories against last year's same weeks, with a per-trading-day check; hold a few matched stores on the old plan at the next review.
6. **Data:** keep product status history and a store sign-off date for every planogram.

## 8. Questions I expect in the presentation

| Question | My answer and evidence |
|---|---|
| Did each review work? Yes or no. | Baby food yes, cat food yes, ice cream no effect, coffee no, sunscreen yes. Scorecard in `category_results`, `seasonality_yoy`, `coffee_recapture` |
| Why did Kitbury drop so much? | Already −12.5% a year, then a 31.6% space cut; the senior SKU fell 19.0% with no cut; the category still grew 4.7% |
| Which store first, and what to ask? | Toowoomba: was the plan set, when, and do the apple purees have their new facings? Photo of the bay |
| Which number should I be careful with? | Ice cream +43.0%, sunscreen −52.5% (season); coffee −0.9% (leftover stock); Joondalup +1.9% (hides a six-week dip); category space growth (0% by design) |
| Why compare with last year for only two categories? | The data starts on 1 November 2024: only ice cream and sunscreen have a full year before both windows |
| Why −3.8% for coffee and not −0.9%? | The capsules' leftover stock ran out on 3 December; without it the after-window is 3.8% lower, and the same weeks a year later confirm it (−4.4%) |
| Could closed days explain any of this? | They move growth by 1.1 points at most and change no verdict; sunscreen's season-adjusted figure is +2.3% per trading day |
| What would you change next time? | Agree the yardstick before go-live, confirm store set-up in week one, run removed stock down first, check each brand's trend before cutting it |
| What don't you know yet? | Whether Toowoomba and Joondalup set the plan, why the capsules were removed, and the margin effect of any of it |
