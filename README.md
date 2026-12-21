# cms_mssp_connector

`cms_mssp_connector` is a dbt project that stages raw CMS MSSP source files into a consistent input layer for downstream analytics.

The project stages MSSP raw tables into a lightweight input layer, adds a
thin intermediate layer over the CMS benchmark workbooks, and derives the
three-way blended benchmark update and projected savings from them. Most models pass source columns through as-is, with a small set of helper macros for safer type normalization such as date and numeric casting. The CMS source data is then passed into the existing cms_alr_connector and medicare_cclf_connector projects, where it is finally inputted into the Tuva models for analytics.

## What It Builds

Models are organized under `models/staging` and materialized as views by default.

Current staging groups:

- `participants`: participant and provider/supplier lists
- `bnex`: beneficiary exclusions and excluded beneficiary MBI crosswalks
- `mcqm`: beneficiary and quality measure files
- `mssp`: MSSP payment and utilization files
- `shadow_bundles`: shadow bundle source files
- `benchmark`: historical benchmark and expenditure/utilization workbooks
- `settlement`: the final settlement (STLMT) workbook's Tables 1, 2, 3, A1 and A2

Model metadata in the `_models.yml` files configures these staging models into the `_stg_input_layer` schema.

Intermediate models live under `models/intermediate` and are materialized as
tables, configured into the `_int_input_layer` schema:

- `benchmark`: typed facts over the BNMRK / AEXPU / QEXPU workbooks
- `member`: enrollment type and CMS prospective risk score per member-month
- `settlement`: the settlement workbook's cells, ranked by delivery and mapped to fields

The staging models are faithful but untyped — one row per worksheet cell, every
value in a text column — so an input to the historical benchmark is a
`(section_code, column_label)` lookup. The intermediate models turn the sheets
the benchmark depends on into facts with canonical dimensions (enrollment type,
benchmark year, report period, comparison column), and rank the repeated CMS
deliveries without choosing between them:

- `int_benchmark_historical` — BNMRK Table 1, every section of the benchmark derivation
- `int_benchmark_acpt` — BNMRK Table 6, the Accountable Care Prospective Trend
- `int_benchmark_trend` — BNMRK Table 2, the trend factor audit trail
- `int_benchmark_risk_scores` — BNMRK Table 1 sections [C] and [D] with Table 4,
  the CMS-HCC risk score inputs by enrollment type and benchmark year
- `int_expenditures_annual` — AEXPU Table 1, by benchmark year
- `int_expenditures_quarterly` — QEXPU Table 1
- `int_expenditures_regional` — QEXPU Table 2, regional expenditures and weights
- `int_settlement_values` — STLMT Tables 1, 2, 3, A1 and A2, one row per cell,
  with the embargoed and unembargoed deliveries ranked and each cell mapped to
  the settlement field it is

They calculate nothing. Deriving the benchmark from these inputs is the job of
the final layer.

`int_member_month_risk` sits alongside them on the `core__member_month` grain
(person, data source, month). It states which MSSP enrollment type the member
is in — from the assignment list's monthly enrollment flag (`EnrollFlag`,
1 ESRD, 2 disabled, 3 aged/dual, 4 aged/non-dual), as CMS types a
person-month, else the populated score column on the 2025+ assignment list,
else the Tuva eligibility codes, with
`ENROLLMENT_TYPE_SOURCE` saying which — and the CMS prospective HCC risk score
the assignment list supplies, read from the per-type column or the monthly
column depending on the file's layout. Assignment-list MBIs are mapped to the
Tuva person id the way the CCLF connector maps them, then through the
excluded-beneficiary crosswalk. Nothing is defaulted: a member-month with no
score keeps its type and a NULL score.

Final models live under `models/final`, are materialized as tables and are
configured into the `input_layer` schema alongside the other connectors' final
models:

- `fct_projected_benchmark_by_enrollment_type` — the per-enrollment-type inputs
  and update factors, ending in the projected updated benchmark expenditure
- `fct_projected_savings` — the ACO-level mean projected benchmark, the
  projected savings percentage, the estimated minimum savings rate, and the two
  comparisons between them
- `fct_projected_benchmark_by_enrollment_type_current` and
  `fct_projected_savings_current` — the default read path over the two facts
  above: the same figures filtered to the latest calculable benchmark delivery,
  one row per ACO, performance year, quarter (and enrollment type), with the
  projected updated benchmark and the ACO's expenditure also expressed per
  member per month (`*_PMPM`, the annual figure divided by twelve)
- `fct_settlement` — CMS's final settled result, one row per ACO and
  performance year: the settlement workbook's Table 2 `[A]`-`[I]` (per
  enrollment type) and Table 3 `[A]`-`[UU]`
- `fct_settlement_risk` — the settlement workbook's Table A1, one row per ACO,
  performance year and enrollment type, a column per letter `[A]`-`[I]`, and
  the `Weighted Average` row as `ENROLLMENT_TYPE = 'weighted_average'`
- `fct_settlement_historical_benchmark` — Table 1's per-enrollment-type rows,
  by benchmark year, with `[L]` (`HISTORICAL_BENCHMARK`)
- `fct_settlement_renormalization` — Table A2's national mean CMS-HCC and
  demographic risk scores, per enrollment type, BY1-BY3 and PY

Two things about their grain govern how they must be queried, and both are
documented at length in `models/final/benchmark/_models.yml`:

- CMS delivers the historical benchmark up to three times for one performance
  year and the deliveries carry different numbers, so every pairing of a
  reported quarter with a benchmark delivery is a row. Filter on
  `IS_LATEST_BENCHMARK_SUBMISSION` for one row per quarter; an unfiltered query
  multiplies rows and averages over three answers to the same question.
- A pairing whose inputs are incomplete keeps its row and carries NULLs, flagged
  `IS_CALCULABLE = false`. The March preliminary delivery ships no Table 6, so
  the prospective trend and everything below it cannot be derived for anything
  paired with it. Dropping the row would be tidier and much harder to notice.

The two `_current` models apply both predicates once, so a consumer that wants
one answer per quarter reads them and never sees the multiplicity. Read the
full-grain facts for reconciliation against a particular delivery.

Two seeds supply what the workbooks do not carry: `seeds/mssp_msr_lookup.csv`,
the minimum savings rate band schedule, and `seeds/mssp_aco_agreement.csv`, the
per-ACO minimum savings rate election and agreement performance year. The second
ships with a synthetic example row only; an ACO with no row takes documented
defaults and every output row it produces is flagged `IS_AGREEMENT_DEFAULTED`.

### Settlement

CMS settles each performance year in a final settlement bundle, around August
to November of the following year, and can deliver it twice: embargoed and
unembargoed. The settlement workbooks in the two copies are byte-identical;
`fct_settlement` reads the unembargoed one when both are there
(`SETTLEMENT_DELIVERY_COUNT` says how many came). Only the embargoed directory
carries the settlement AALR and the AEXPU; the unembargoed one has neither.

The facts read the workbook's results and never recompute them. Every field
has a meaningful name and its CMS code, documented with CMS's footnote meaning
in `models/final/settlement/_models.yml`. Y/N flags and text results stay text
(Table 3 `[P]`, `[T]`, `[W]`, `[Z]`, `[AA]`, `[BB]`, `[II]`). `[BB]`
(`MET_LOW_REVENUE_SHARING_CRITERIA`) is the low-revenue criteria flag; the
low-revenue outcome shows in `FINAL_SHARING_RATE` (`[CC]`) and the payment
fields (`[EE]`, `[HH]`).

Each field is mapped to one cell by its labels: the sheet, the row's `[X]`
code (Table A2's block title; Table A1's letters label its columns), the row's
kind and enrollment type, and the column (Table 2's `Benchmark Period` or
`Performance Year`, Table 1's `BY1`-`BY3` or `Benchmark`, Table A1's letter).
`macros/settlement_fields.sql` holds the map. CMS's blank, an en dash, is NULL,
and a figure in E-notation reads as its number. Four tests keep the map honest
on every delivery: `assert_settlement_cells_are_mapped` (a value no field
reads), `assert_settlement_fields_are_present` (a field whose cell is missing),
`assert_settlement_fields_are_numeric` (a figure that does not parse), and
`assert_settlement_cross_table_identities`, which checks the figures CMS's
footnotes tie together: Table 2 `[C]` = A1 `[I]`, Table 2 `[A]` = Table 1
`[L]`, Table 3 `[D]` = Table 2 `[H]`, Table 3 `[F]` = Table 2 `[I]`, and
`[MM]` = `[HH]` - `[KK]`.

`int_expenditures_annual` leaves out the AEXPU workbook the settlement bundle
also carries: it reports the performance year, not a benchmark year.

### Settled and projected years

A performance year is **settled** when `fct_settlement` has a row for the ACO
and year, and **open** until then. The savings and benchmark facts show both
kinds of year the same way: the projection from the quarterly reports, and,
for a settled year, CMS's final figures **beside** it.

- `IS_SETTLED` on every row of `fct_projected_savings`,
  `fct_projected_savings_current`, `fct_projected_benchmark_by_enrollment_type`,
  `fct_projected_benchmark_by_enrollment_type_current`,
  `fact_benchmark_aco_quarter` and `fact_member_month_benchmark` says which
  kind of year the row is in.
- In a settled year, `SETTLEMENT_*` columns carry the final figures from
  `fct_settlement`, copied as written, with `SETTLEMENT_SUBMISSION_ID` naming
  the delivery. In an open year they are all NULL.
- The projection's own columns never change. A settled year keeps every
  quarterly projection, so each can be compared with the final row by
  row; an open year comes out exactly as it did before settlement columns
  existed.

Which settlement columns a fact carries follows its grain:

| Facts | Settlement columns |
| --- | --- |
| `fct_projected_savings`, its `_current` version, `fact_benchmark_aco_quarter` (one row per ACO and quarter) | `SETTLEMENT_UPDATED_BENCHMARK` (T2 `[I]`, beside `[P]`), `SETTLEMENT_PER_CAPITA_EXPENDITURE` (T3 `[E]`, beside `[Q]`), `SETTLEMENT_TOTAL_SAVINGS` / `_TOTAL_LOSSES` (`[J]`, `[K]`), `SETTLEMENT_MINIMUM_SAVINGS_RATE` (`[L]`, beside `ESTIMATED_MSR`), `SETTLEMENT_SAVINGS_OR_LOSSES_REALIZED` (`[P]`, text, beside `SAVINGS_STATUS`), `SETTLEMENT_FINAL_SHARING_RATE` (`[CC]`), `SETTLEMENT_SHARED_SAVINGS` (`[EE]`), `SETTLEMENT_EARNED_PERFORMANCE_PAYMENT` (`[HH]`), `SETTLEMENT_NET_EARNED_PERFORMANCE_PAYMENT` (`[MM]`), `SETTLEMENT_PAYMENT_DUE_TO_CMS` (`[UU]`) |
| `fct_projected_benchmark_by_enrollment_type` and its `_current` version (one row per enrollment type) | the row's own type: `SETTLEMENT_UPDATED_BENCHMARK` (T2 `[G]`, beside `[M]`), `SETTLEMENT_BENEFICIARY_PROPORTION` (T2 `[H]`, beside `[O]`), `SETTLEMENT_PER_CAPITA_EXPENDITURE` (T3 `[C]`) |
| `fact_member_month_benchmark` (one row per member-month) | `SETTLEMENT_FLAT_BENCHMARK_PMPM` (T2 `[I]` / 12, beside the flat rate) and `SETTLEMENT_ENROLLMENT_TYPE_BENCHMARK_PMPM` (T2 `[G]` / 12 at the month's settlement type, beside the type rate) |

**How far off was each quarterly report?** The settlement joins on ACO and
performance year, so every quarter row of a settled year carries it, in
`fct_projected_savings` on every benchmark delivery as well. Beside each
row's own `PROJECTED_SAVINGS_PERCENTAGE`, the ACO-level facts carry:

- `SETTLEMENT_SAVINGS_PERCENTAGE`: the projection's `[R] = ([P] - [Q]) / [P]`
  on CMS's settled figures, `(T2 [I] - T3 [E]) / T2 [I]`, with the same sign
  and denominator. CMS prints no savings-rate letter; this equals Table 3
  `[I] / [H]`, the rate CMS compares with the MSR.
- `SETTLEMENT_SAVINGS_PERCENTAGE_DIFFERENCE`: settled minus projected,
  positive where the settlement came out better than that quarter projected.
  NULL in an open year and where the row's projection is not calculable.

So one query over `fct_projected_savings_current` (one row per quarter) or
`fct_projected_savings` (every delivery) answers it for any ACO:

```sql
select ACO_ID, PERFORMANCE_YEAR, PERIOD,
       PROJECTED_SAVINGS_PERCENTAGE, SETTLEMENT_SAVINGS_PERCENTAGE,
       SETTLEMENT_SAVINGS_PERCENTAGE_DIFFERENCE
from fct_projected_savings_current
where IS_SETTLED
order by ACO_ID, PERFORMANCE_YEAR, QUARTER_NUM
```

`fact_benchmark_aco_quarter` does the same for the risk ratio, on each
quarter's latest delivery, against CMS's printed Table A1
(`fct_settlement_risk`), not the M-SETTLE `SETTLEMENT_*` ratios recomputed
from the settlement population:

- `SETTLEMENT_UNCAPPED_RISK_RATIO_<TYPE>` (A1 `[D]`) beside
  `RISK_RATIO_<TYPE>`, and `SETTLEMENT_UNCAPPED_RISK_RATIO_DIFFERENCE_<TYPE>`,
  settled minus projected.
- `SETTLEMENT_WEIGHTED_UNCAPPED_RISK_RATIO`, the sum of A1 `[A]` x `[D]`
  over the four types, beside `AGGREGATE_RISK_RATIO`, which weights by the
  same formula on the quarter's own person years, and
  `SETTLEMENT_WEIGHTED_UNCAPPED_RISK_RATIO_DIFFERENCE`. The sum agrees with
  A1's printed Weighted Average `[D]` to CMS's rounding; a warn test
  reports it if not.

Only the uncapped ratios are compared. The projection's CMS-method clipped
ratios (`RISK_RATIO_CLIPPED_<TYPE>`) clip at a flat
`1 + mssp_risk_score_cap` and omit the aggregate demographic growth that
CMS adds to the cap (A1 `[H]` = weighted `[G]` + 0.03, which clips each
type above it; specifications section 3.2.4.2, 87 FR 69935), so a
difference against A1 `[I]` would measure the cap level, not projection
error.

The ACO-level dollar outcomes stay off the enrollment-type and member-month
facts, where they would repeat on every row and sum to a multiple of
themselves. The settled-year risk columns (`SETTLEMENT_*` risk ratios,
weights and cap in `fact_benchmark_aco_quarter`, and the settlement type,
score and ratios in `fact_member_month_benchmark`) are computed from the
settlement population and sit beside the projection in the same way.

`fact_member_month_benchmark` takes `ACO_ID` from the year's projection, so
a month in a year with no quarterly projection is not shown as settled.

**Why beside, not instead.** Decided 2026-11-22 (TUVA-160). Replacing the
projection with the settlement would make one column mean two things
depending on the year, so a report could not tell a projection from CMS's
final figure, and it would erase the Q4 projection that settlement is the
test of. Beside, the status is a column of its own, the projection is
comparable with the outcome, and an open year is untouched. The same decision
governs the member side: the settlement AALR never decides a month's
population, type or score. Those stay on the quarterly assignment lists; the
settlement population is exposed through `cms_alr_connector`'s
`aalr_settlement_population` and read only for the `SETTLEMENT_*` columns.

### Which member-months count as assigned

`int_member_month_risk` and `cms_alr_connector` read the same assignment
lists but ask different questions (decision D1, TUVA-127). This section is
the canonical explanation; the model docs point here.

- **ALR asks "what is the best data for this person-month?"** For each ACO
  and month, `aalr_governing_file` takes one file from those delivered that
  cover the month. It chooses in this order:
  1. the earliest performance year;
  2. within that year, the benchmark-year file, then the quarterly lists
     from Q4 back to Q1, with the initial assignment file last;
  3. the latest redelivery.

  A beneficiary that file doesn't list isn't enrolled that month. ALR's
  `enrollment` model feeds CCLF eligibility, and so Tuva's
  `core__member_month`.
- **This connector asks "was this person assigned in the performance year
  that contains this month?"** An assignment-list row counts for a month
  only if its file reports that month's year, and only from the earliest
  package that reports the year. The year a file reports is the year in its
  name. `AALR.Y2024` reports 2024 and `QALR.2026Q1` reports 2026. A file
  with neither, such as PY2025's initial assignment file `AALR.D25…`,
  reports its package year, 2025. So the 2025 rows on `QALR.2026Q1` don't
  count for 2025.

The connector asks its question because the benchmark is set per
performance year. A member-month is benchmarked against its own year's
projection, so the risk score has to be on that year's model and
normalisation basis.

**With a complete file history, the two rules agree on every month.**
ALR picks one file per ACO and month, not per beneficiary. Every month of
year Y is covered by PY Y's own quarterly lists, and Q4 covers the whole
year. No earlier performance year covers it, so ALR picks a PY Y file.
Months before the ACO's first performance year are covered by that
package's benchmark-year files, which outrank the initial file. In both
cases the governing file reports the month's own year, and this connector
takes the same row. If a beneficiary isn't on the governing file, both
rules leave the month unassigned. One example is a member newly assigned
in PY2026 who isn't on PY2025's Q4 list.

**They disagree only while a file is missing.** ALR then governs from a
file that reports another year:

| File missing | Months affected (example) | ALR governs from | This connector, and why |
| --- | --- | --- | --- |
| A benchmark-year file | 2023-10..12 when a PY2025 package has no `AALR.Y2023` | PY2025's initial file, which covers 2023-10..2024-09 | Unassigned. These months are the lookback window CMS used to assign for PY2025. They are not assignment in 2023, and the scores are on PY2025's basis. |
| The year's own Q4 list | 2025-10..12 before `QALR.2025Q4` arrives, once PY2026 has delivered `QALR.2026Q1` or `AALR.Y2025` | the PY2026 file | Unassigned. That file lists PY2026 assignment on PY2026's model, and PY2025's benchmark counts PY2025 assignment. |

When the missing file arrives, both rules switch to it and agree.

**What an analyst sees.** Those member-months still appear in
`core__member_month`, `fact_member_months` and
`fact_member_month_benchmark`, because the spine is never filtered. They
carry `IS_ASSIGNED = false`, a NULL risk score and risk-adjusted rate, and
an enrollment type from the enrollment-flag or eligibility fallback. Count assigned
member-months with `IS_ASSIGNED`, not with rows.

For example, take a store holding PY2025's Q1 to Q3 lists and PY2026's
`2026Q1`, but not yet PY2025's Q4. A member on all of them has 12
member-months for 2025 in Tuva but 9 assigned here, January to September.
When `QALR.2025Q4` lands, all 12 are assigned.

The synthetic fixtures have no `Y2023` file and no `2025Q4`, so 185 of
their 976 ALR person-months fall in these two groups. TUVA-130 measures
the gap on real deliveries. The unit tests
`test_month_rule_leaves_off_year_governing_rows_unassigned` and
`test_month_rule_agrees_with_alr_on_a_complete_file_history` pin both
sides.

### Tuva semantic layer

The Tuva semantic layer is a separate package in Tuva 1.0:
`tuva-health/semantic-layer` (dbt package name `semantic_layer`), installed by
`packages.yml` together with the marts it builds on (see
[Dependencies](#dependencies)). Installing it is the opt-in; there is no
`semantic_layer_enabled` var any more. The same `build` phase that populates
the Tuva marts builds it: 19 facts and dimensions (`fact_member_months`,
`fact_claims`, `fact_risk_scores`, `dim_member`, `dim_date`, and the rest)
plus their `semantic_layer__stg_*` staging models, all placed in the
`semantic_layer` schema. The 19 facts and dimensions are part of the build
contract: `scripts/verify_manifest.py` requires every one of them
(`model.semantic_layer.semantic_layer__<name>`) to be enabled and placed in
`semantic_layer`, so a manifest that drops the semantic layer fails the
verifier before anything is released. Semantic layer 1.0 no longer has
`dim_condition`, `fact_expected_values` or `fact_member_condition_bridge`,
which the Tuva 0.17 semantic layer built; condition flags now come from the
CMS chronic conditions package (see [Dependencies](#dependencies)). After a
run, `fact_member_months` carries one row per member-month with the paid
amounts and risk scores populated.

The connector adds two facts of its own to that schema, under
`models/final/semantic_layer`:

- `fact_member_month_benchmark` — the benchmark applied to every member-month,
  keyed on the same `MEMBER_MONTH_ID` as `fact_member_months` so Power BI and
  Dash join the two one to one. `MEMBER_MONTH_SK` is still carried but is
  deprecated: semantic layer 1.0 no longer guarantees it unique, so join on
  `MEMBER_MONTH_ID`. Three per-member-per-month rates: the flat
  rate (`[P] / 12`, the ACO mean projected updated benchmark, identical for
  every member), the enrollment-type rate (`[M] / 12` for the member's type),
  and the risk-adjusted rate (the enrollment-type rate times the member's CMS
  prospective HCC score over the BY3 CMS-HCC score `[C]` for that type,
  uncapped), plus that rate under the ACO's aggregate cap
  (`RISK_ADJUSTED_BENCHMARK_PMPM_CAPPED`, the uncapped rate times the year's
  `CAP_FACTOR` from `fact_benchmark_aco_quarter`). Each row also carries the
  enrollment type, the member's score and its source, the BY3 type score, the
  risk ratio, the cap factor, the actual total and medical paid, and the
  variance of medical paid to each rate: the benchmark covers Parts A and B
  only, so the Part D pharmacy spend in total paid is left out of it.

  One projection serves each performance year — the calendar year of the
  member-month — by default the latest calculable quarter of that year on the
  latest benchmark delivery, and its period, quarter and submission ids are
  carried on every row so a consumer can see which CMS delivery it is reading.
  A member with no CMS score gets a NULL risk-adjusted rate and a NULL
  `RISK_SCORE_SOURCE` while the flat and type rates are still filled; a
  member-month in a year with no calculable projection keeps its row with
  NULL rates and `HAS_BENCHMARK = false`, so the one-to-one join holds across
  the whole spine. The spine has no ACO on it and the connector is deployed
  one ACO at a time, so the projection joins on performance year alone; a
  warn-level test reports a year with more than one ACO. The verifier
  requires the fact to be enabled and placed in `semantic_layer`.

  Two singular tests reconcile the rates: the risk-adjusted rate summed over
  assigned member-months must equal the type rate times the sum of the risk
  ratios for every year and type, and — at warn severity — the flat rate
  times assigned member-months should reconcile to `[P]` times the quarterly
  report's person years, where the difference is assignment timing (the next
  performance year's assignment lists reach back into this year's second
  half). The test header documents the observed gap and the band it accepts.

- `fact_benchmark_aco_quarter` — the ACO-level view a dashboard opens with:
  one row per ACO, performance year and reported quarter on the latest
  calculable delivery, with the benchmark and expenditure per member per
  month (`[P] / 12`, `[Q] / 12`), the projected savings percentage, the
  estimated MSR and its basis, the savings status, and the risk adjustment
  block. The quarter that serves `fact_member_month_benchmark` for the year
  is flagged `IS_CURRENT_PROJECTION`, chosen by the same rule (highest
  quarter, lowest ACO on ties), and a singular test holds the two facts to
  the same choice.

  The risk adjustment block reproduces the cap of 42 CFR 425.605(a)(1)(ii)
  as far as the delivery allows. Per enrollment type, the PY-to-BY3 risk
  ratio is the mean CMS prospective HCC score over the year's assigned,
  scored member-months divided by the BY3 `[C]` for the type. The aggregate
  ratio `R` is their weighted mean with the regulation's weights — person
  years times historical benchmark expenditure per type, 425.605(a)(1)(ii)(C)
  as finalised at 87 FR 69946. The cap is applied at the aggregate: with
  `mssp_risk_score_cap` (default `0.03`, the regulation's 3 percentage
  points) the bound is `1 + cap`; where `R` exceeds it the cap factor is
  `bound / R`, otherwise exactly 1 — the cap is one-sided, as the regulation
  is (positive adjustments only; CMS declined a floor at 87 FR 69942), so a
  decrease in the aggregate ratio passes through uncapped. Every enrollment
  type — and through the member fact every member — is rescaled by that one
  factor, so relative risk between members is preserved and the capped
  member rates sum to the risk-adjusted ACO benchmark (`Σ enrollment
  proportion x [M] x ratio x factor`, exposed annual and PMPM) applied to
  the member mix.

  That single factor is a project convention. CMS applies the cap per type
  (42 CFR 425.605(a)(1)(ii)(B); 87 FR 69935, Step 7): where `R` exceeds the
  bound each type's ratio is clipped at the bound, so a type below it keeps
  its ratio and a type above it is cut to the bound, and where `R` is
  within the bound no type is clipped even if one exceeds it on its own.
  The fact carries that method beside the single factor:
  `RISK_RATIO_CLIPPED_<TYPE>`, `RISK_ADJUSTED_BENCHMARK_CMS` (`Σ enrollment
  proportion x [M] x clipped ratio`, annual and PMPM) and
  `RISK_ADJUSTED_BENCHMARK_METHOD_DIFFERENCE` (CMS minus single-factor,
  exactly 0 wherever the cap does not bind). The two differ, in general,
  wherever the cap binds — most visibly when the types straddle the bound,
  since only the types above it are cut. `fact_member_month_benchmark`
  keeps the single factor alone: one number per year is what lets every
  member's capped rate stay its uncapped rate times that number, preserves
  relative risk between members of different types, and makes the member
  rows add up to the ACO figure.

  The regulation's upper bound is the ACO's demographic risk score growth
  plus 3 points; that growth term is not in the delivery, so the default is
  the flat cap and a labelled scenario projects a stand-in from the BNMRK
  Table 4 national mean scores instead: per type, the BY1-to-BY3 growth
  annualised over two years and compounded from the BY3 calendar year (the
  parameters sheet's `Benchmark Year 3 (BY3)` expenditure and risk score
  period) to the performance year, aggregated with the same weights.
  `NATIONAL_GROWTH_PROJECTED`, `CAP_UPPER_BOUND_SCENARIO`,
  `CAP_FACTOR_SCENARIO` and `IS_CAP_BINDING_SCENARIO` sit beside the flat-cap
  columns and are informational. Swapping in a factor CMS publishes is a
  change to the variable, not the model.

  In-year, the PY scores are BY3-year scores, and `PY_RISK_SCORE_BASIS` says
  so (`by3_year_scores`). The quarterly and initial assignment lists score
  each beneficiary in a per-type column (`ESRD_SCORE`, `DIS_SCORE`,
  `AGDU_SCORE`, `AGND_SCORE`) that holds the most recent payment year CMS
  has scored. During the performance year that is the BY3 year, not the PY:
  the PY's own scores appear only in the settlement AALR's monthly
  `BENE_RSK_R_SCRE_NN` columns, after the year closes. So the in-year ratio
  is a projection that assumes the ACO's scores stay flat from BY3 to the
  PY: it compares the current population's BY3-year scores with the BY3
  `[C]`, and is not CMS's settled ratio. The column is read from the score
  source, so a year scored from monthly columns reads
  `performance_year_scores`, and one scored from both reads `mixed`.

  Each member-month is typed by its monthly EnrollFlag, as CMS types a
  person-month, and not by which score column is filled: the column reflects
  the member's type in the scored payment year, which can differ. Such a
  month keeps the one score the list carries and enters the mean of its
  flag's type, so a member who changed type since the scored year
  contributes a score from the other type's model. The quarterly list has no
  other score for the month, and CMS's own settlement types the month by
  the flag too.

  Settled years carry CMS's settlement view beside the projection
  (TUVA-162). Once the settlement AALR is delivered, the PY's own scores
  exist, and the facts compute Table A1 from them by method M-SETTLE:
  `int_settlement_member_month_risk` types each eligible person-month of the
  settlement population (`aalr_settlement_population`, latest delivery) by
  its EnrollFlag and reads that month's `BENE_RSK_R_SCRE_NN` as printed;
  `int_settlement_risk_ratio` takes the person-month means per type ([C],
  [F]), divides by the settlement workbook's BY3 [B] and [E] (not the
  benchmark report's: CMS rescores some BY3 beneficiaries at
  reconciliation), weights by Table 1 [L] times person years ([A]), and
  applies A1's cap: [H] is the weighted [G] plus 0.03, and when the
  weighted [D] exceeds [H], each type whose [D] is above [H] is set to
  [H] while a type at or below it keeps its [D] ([I], the specifications'
  section 3.2.4.2 Steps 6-7 and 87 FR 69935; Step 6 says "greater than or
  equal to" where 425.605(a)(1)(ii)(B) says "exceeds", and the model
  follows the regulation). `fact_benchmark_aco_quarter`
  carries the result as `SETTLEMENT_*` columns on every quarter row of the
  settled year, and `fact_member_month_benchmark` carries the month's
  settlement type, score, ratio and final [I]. The projection's own columns
  do not change. A warn-level test holds the fact's settlement columns to
  the workbook's own A1 within a relative 1e-4. A unit test pins the
  arithmetic.

  Unscored months are left out of the mean: an assigned, typed month with no
  score is not counted as zero or as the type's average. This is an
  assumption, not a CMS rule, and it holds for settled years too (the month
  still counts as a person year there). Real data checked so far had no
  unscored eligible months, so the effect has not been observed.

  Everything is NULL-safe and nothing is defaulted: a type with no assigned,
  scored member-months leaves the aggregate, the factor and the capped
  columns NULL for the year rather than treating the type as unchanged. A
  unit test pins the aggregate ratio, the cap above the bound, the pass-
  through below it, the no-cap case, the NULL cascade, the scenario, and
  the two capping methods agreeing within the bound and parting where the
  types straddle it; singular tests assert that the capped
  member rates reconcile to the ACO fact's ratios and factor (an error, and
  one that fails if the factor is dropped) and that the two facts agree on
  the projection; and the verifier requires the fact in `semantic_layer`.

## Expected Source Data

Sources are defined against a single source named `mssp_raw` and are read from:

- `database: {{ var('input_database') }}`
- `schema: {{ var('input_schema') }}`

Default values in `dbt_project.yml`:

- `input_database: tuva`
- `input_schema: raw_data`

Expected source tables include:

- `participants_list`
- `provider_and_supplier_list`
- `beneficiary_exclusions`
- `excluded_beneficiary_mbi_xref`
- `mcqm_beneficiaries`
- `mcqm_dm_001ssp`
- `mcqm_bcs_112ssp`
- `mcqm_dep_134ssp`
- `mcqm_htn_236ssp`
- `baip_beneficiary_advanced_investment_payment`
- `beur_beneficiary_expenditure_utilization_report`
- `ncbp_non_claims_based_payments`
- `shadow_bundles_dm`
- `shadow_bundles_epi`
- `shadow_bundles_hh`
- `shadow_bundles_hs`
- `shadow_bundles_ip`
- `shadow_bundles_opl`
- `shadow_bundles_pb`
- `shadow_bundles_sn`

The `benchmark` group reads the CMS report workbooks, which arrive as three
families — `BNMRK` (Historical Benchmark), `AEXPU` (annual Expenditure &
Utilization, one workbook per benchmark year) and `QEXPU` (quarterly). Their
worksheets are loaded one row per cell, so all twenty tables share a single
long/tidy column contract:

- `bnmrk_table_1`
- `bnmrk_table_1a`
- `bnmrk_table_1b`
- `bnmrk_table_1c`
- `bnmrk_table_2`
- `bnmrk_table_3`
- `bnmrk_table_4`
- `bnmrk_table_5`
- `bnmrk_table_6`
- `bnmrk_parameters`
- `aexpu_table_1`
- `aexpu_table_1a`
- `aexpu_table_3`
- `aexpu_table_4`
- `aexpu_table_4a`
- `aexpu_parameters`
- `qexpu_table_1`
- `qexpu_table_2`
- `qexpu_table_3`
- `qexpu_parameters`

The settlement (`STLMT`) workbook loads the same way, with three more grammar
columns (`block_label`, `row_kind`, `column_code`) and `is_embargoed`
(workbook contract 1.3.0). The connector reads five of its tables,
`stlmt_table_1`, `stlmt_table_2`, `stlmt_table_3`, `stlmt_table_a1` and
`stlmt_table_a2`.

Some of these are legitimately absent from a given delivery rather than missing:
`bnmrk_table_6` does not appear in the preliminary benchmark delivery, and
`aexpu_table_1a` / `aexpu_table_4a` are shipped for the first two benchmark
years only.

## Dependencies

`packages.yml` pins every dbt package to a release tag; `package-lock.yml`
records the commits they resolved to, and `scripts/verify_manifest.py`
checks a release against it.

[cms_mssp_pipeline](https://github.com/tuva-health/cms_mssp_pipeline) writes
the raw tables this connector reads, so the two are released in pairs:

| cms_mssp_connector | cms_mssp_pipeline | medicare_cclf_connector (via cms_alr_connector) |
|---|---|---|
| v1.2.0 | v0.6.0 | v1.0.4 (cms_alr_connector v1.3.0) |
| v1.1.1 | v0.5.0 | v1.0.4 (cms_alr_connector v1.2.1) |
| v1.1.0 | v0.5.0 | v1.0.3 (cms_alr_connector v1.2.0) |
| v1.0.1 | v0.4.0 | v1.0.2 (cms_alr_connector v1.1.1) |

- `dbt-labs/dbt_utils`
- `tuva-health/cms_alr_connector` `v1.3.0`, which brings
  `tuva-health/medicare_cclf_connector` `v1.0.4` and Tuva Core `v1.0.0`
  (`tuva-health/tuva-core`, dbt package name `the_tuva_project`). v1.1.0
  publishes the monthly enrollment flag on `enrollment.enroll_flag`, which
  `int_member_month_risk` types member-months from; v1.2.0 adds
  `aalr_settlement_population`, which the settlement risk models read.
- the Tuva semantic layer, `tuva-health/semantic-layer` `v1.0.0` (dbt package
  name `semantic_layer`). Its README asks the root project to declare Tuva
  Core and the five marts it builds on, so `packages.yml` lists them too, all
  at `v1.0.0`: `tuva-core`, `ahrq_quality_indicators`, `ccsr`, `cms_hcc`,
  `nyu_ed_classification` and `quality_measures`.
- Tuva's CMS chronic conditions, `tuva-health/cms_chronic_conditions`
  `v1.0.0` (dbt package name `cms_chronic_conditions`). Tuva 1.0 retired its
  own chronic conditions, and this package replaces them. It reads Tuva Core
  only and builds `cms_chronic_conditions_long` (one row per person,
  condition, evidence event and data source) and `cms_chronic_conditions_wide`
  (one row per person and data source, a 0/1 column per condition) in the
  `chronic_conditions` schema. That schema also gets the package's condition
  hierarchy seed (`cms_chronic_conditions_hierarchy`, loaded in the same
  `build`) and its three `stg_cms_chronic_condition_*` staging tables. `scripts/verify_manifest.py` requires both
  models (`model.cms_chronic_conditions.cms_chronic_conditions__<name>`) to be
  enabled and placed in `chronic_conditions`. The GitHub repository
  `tuva-health/chronic_conditions` redirects here; pin `cms_chronic_conditions`.

`dbt_project.yml` sets `require_ref_searches_node_package_before_root`, as
Tuva Core 1.0 and the CMS connectors require. dbt reads flags only from the
root project, so a client project that installs this connector as a package
must set it too.

Install packages with:

```bash
dbt deps
```

## Setup

1. Configure your dbt profile so the project can connect to your warehouse.
2. Ensure the profile name used by this project is available as `cms_mssp_connector` or update `profile:` in `dbt_project.yml`.
3. Load the MSSP raw tables into the configured `input_database` and `input_schema`.
4. Install dependencies with `dbt deps`.

If your raw data lives somewhere other than the defaults, override the vars at runtime:

```bash
dbt run --vars '{input_database: my_database, input_schema: my_schema}'
```

## Common Commands

Install dependencies:

```bash
dbt deps
```

Build everything:

```bash
dbt build
```

Run only staging models:

```bash
dbt run --select staging
```

Run a single model group:

```bash
dbt run --select staging.mcqm
```

Run tests:

```bash
dbt test
```

Build and test everything on a local DuckDB file from the synthetic fixtures,
with no warehouse and no credentials (see `integration_tests/README.md`):

```bash
scripts/dbt-local deps
scripts/dbt-local seed --full-refresh --select package:integration_tests
scripts/dbt-local build --full-refresh --exclude package:integration_tests,resource_type:seed
```

Generate docs:

```bash
dbt docs generate
dbt docs serve
```

## Release Image

A release is one immutable image built from a clean clone whose `HEAD` is the
agreed release commit. `scripts/build_release_image.sh` builds it for
`linux/amd64` with `scripts/build_image.sh` (the one build recipe, shared with
the release workflow), pushes it under the release ID as its tag, resolves the
pushed `repository@sha256:` digest from ECR and binds that digest to the
metadata baked into the image:

```bash
uv run --frozen scripts/build_release_image.sh <registry>/<repository> <release-id>
```

- The clone must be clean (git-ignored tooling and `release-metadata/` do not
  count) and `HEAD` must equal `RELEASE_REF`, which defaults to `origin/main`.
  When convergence is local-only and no published `main` exists, point it at the
  ref you actually release from instead — a local branch such as
  `RELEASE_REF=main`, the remote-tracking ref of a local canonical clone such as
  `canonical-local/main`, or a full commit ID — no ref rewriting is needed.
- The ECR repository must enforce `IMMUTABLE` tags; `AWS_REGION` defaults to the
  region encoded in the registry host name.
- The script writes `release-metadata/<release-id>.json` (git-ignored) whose
  `image_reference` is the `repository@sha256:` digest. Pin task definitions to
  that digest, never to the tag.

## Continuous Integration

`.github/workflows/ci.yml` runs on every pull request to `main` and on every
push to `main`, with no warehouse access and no secrets. Changes land
on `main` only through a pull request whose required checks are green on a
branch that is up to date with `main` (no approvals required; no force-push or
deletion; merge commits and squash merges, not rebase merges). Its six jobs
are those required checks; their names are what the protection rule matches,
so rename one only together with the rule:

- `test` — `uv sync --frozen` then the contract tests under `tests/`
  (runtime, manifest, release and dependency contracts).
- `lock` — `uv lock --check`: `uv.lock` agrees with `pyproject.toml`.
- `dbt-parse` — `dbt deps`, then `dbt parse` for the `dev` and `prod` targets
  against a placeholder Snowflake profile rendered from
  `config/profiles.example.yml` by `scripts/render_placeholder_profile.sh`,
  followed by `scripts/verify_manifest.py` on each manifest with that target's
  placeholder database. `dbt parse` opens no connection, so this proves the
  project parses under the pinned dbt and that the accepted output set and its
  placement hold, without a warehouse.
- `shell` — `shellcheck` on `scripts/*.sh`.
- `image` — `docker build` of the release image for `linux/amd64` with the
  same build arguments as `scripts/build_release_image.sh`, without a push.
  The Dockerfile copies `config/profiles.yml` into the image, so the job
  renders the same placeholder profile into the build context first.
- `dbt build / duckdb` — the `integration_tests` project on a local DuckDB
  file: `dbt deps`, `dbt parse`, `dbt seed` of the synthetic fixtures, then
  `dbt build` of this connector, `cms_alr_connector`,
  `medicare_cclf_connector`, Tuva Core and the semantic-layer stack, with the
  connector's unit and data tests. The fixtures are CMS-consistent (see
  `integration_tests/README.md`), so the benchmark path produces real
  output and every test runs at its own severity. The check name matches the
  CMS connectors' DuckDB jobs. It is new; adding it to the protection rule is TUVA-129.

`dbt build / duckdb` is the only job that runs dbt against data, and only
synthetic data. Runs against a warehouse with real data remain in the client
repositories.

`.github/workflows/release.yml` is the release gate (see [Releases](#releases)).
Any trigger other than a tag push is a dry run: `workflow_dispatch`, or a pull
request that changes `release.yml`, `Dockerfile`, `scripts/build_image.sh`,
`scripts/create_release_metadata.py` or `scripts/release_notes.py`. A dry run
does everything except create the Release, and uploads the notes and assets as
the `release-dry-run-<tag>` artifact. It is not a required check.

## Releases

Releases are semver tags `vX.Y.Z` on `main`. Pushing the tag runs
`.github/workflows/release.yml`, which creates a GitHub Release marked
**pre-release** carrying the CHANGELOG section, the workbook contract version
(`[tool.cms_mssp_connector] workbook_contract` in `pyproject.toml`: the
`cms_mssp_pipeline` export the benchmark models read), the image digests, and
the release metadata. A maintainer then marks it the latest release.

**No image is published.** Each client builds its own image (with its own dbt
profile baked in) and pushes it to its own registry with
`scripts/build_release_image.sh`. The release proves the tag builds and
records what it builds to.

### Cutting a release

1. On a branch, bump `version` in `pyproject.toml`, move the `[Unreleased]`
   CHANGELOG entries under `## [X.Y.Z] - <date>`, and bump `workbook_contract`
   if the models now read a different contract version. Land it on `main`
   through a PR.
2. Tag the merge commit on `main` and push the tag:

   ```bash
   git fetch origin && git tag -a vX.Y.Z origin/main -m "vX.Y.Z" && git push origin vX.Y.Z
   ```

3. The workflow refuses the tag unless the commit is on `main`, the tag equals
   `v` + the `pyproject.toml` version, and CHANGELOG has a non-empty section
   for it. It then builds the image with `scripts/build_image.sh` against the
   placeholder profile (`linux/amd64`, loaded locally, no push, no cache),
   binds the baked metadata with `scripts/create_release_metadata.py release
   --local-image`, rebuilds on a second runner, and creates the pre-release
   with `release-metadata-<tag>.json` and `image-digests-<tag>.json` attached.
4. Mark the release as the latest, which also clears the pre-release flag:

   ```bash
   gh release edit vX.Y.Z --prerelease=false --latest
   ```

### Release digests and metadata

The image digests and `release-metadata-<tag>.json` a release records are
Tuva's internal record of what the tag built, not a target for a client build;
clients follow *Consuming a release in a client fork* below.

Maintainer note: the connector image is **not** byte-reproducible, so the
release's rebuild is expected to report a different config digest. Two CI
builds of one commit differ in:

- the dbt manifests (`target/manifest.json`, `target/prod/manifest.json`): dbt
  stamps every node with a `created_at` time at parse, so the manifests, their
  `manifest_sha256` in `release-metadata.json`, and the image digest change on
  every build;
- the `uv sync` layer: some compiled `.pyc` files, and
  `dbt/adapters/__init__.py`, which more than one installed package ships; its
  content varied between builds depending on which package was installed last;
- the `.git` metadata of the dbt packages `dbt deps` clones from git.

The build still sets `SOURCE_DATE_EPOCH` to the commit time, rewrites layer
timestamps to it, and turns off attestations, and the base images and Debian
snapshot are pinned, so every layer outside those three reproduces.

### Consuming a release in a client fork

The whole loop, from merging the tag to deploying it, is in
`cms_mssp_pipeline`'s
[`docs/client-release-consumption.md`](https://github.com/tuva-health/cms_mssp_pipeline/blob/main/docs/client-release-consumption.md).
A fork consumes a pipeline release and a connector release together, so pick a
connector release whose `workbook_contract` (in its release notes) is the
contract the pipeline release exports.

A fork proves it runs a connector release with **git**, not by comparing
images: its commit contains the tag and differs from it only in client-specific
paths. It then builds and deploys its own image from that commit as usual; it
does not rebuild the tag or compare against the release's digests or metadata.
With `upstream` as the fork's remote for this repository:

1. **Merge the tag** through an `upstream-sync/vX.Y.Z` branch and a PR into the
   fork's `main`, merging (never rebasing), never a `main` tip:

   ```bash
   git fetch upstream --tags
   git rev-parse 'vX.Y.Z^{commit}'     # must equal "Source commit" in the release notes
   git switch -c upstream-sync/vX.Y.Z main
   git merge --no-ff vX.Y.Z -m "Merge cms_mssp_connector vX.Y.Z"
   ```

2. **Check conformance** on the commit you will deploy. It must print `PASS`:

   ```bash
   scripts/check_release_conformance.sh vX.Y.Z           # checks HEAD; or name a commit
   # or run the release's own copy of the check:
   git show vX.Y.Z:scripts/check_release_conformance.sh | sh -s -- vX.Y.Z
   ```

   `PASS` means `git merge-base --is-ancestor vX.Y.Z HEAD` holds and every path
   in `git diff --name-only vX.Y.Z HEAD` is one of the connector's
   client-specific paths:

   | Path | Why it is the fork's |
   | --- | --- |
   | `config/profiles.yml` | The fork's dbt profile (account, role, warehouse, target databases), baked into the image. Canonical ships only `config/profiles.example.yml`. |
   | `.gitignore` | Canonical ignores `config/profiles.yml`; a fork that commits its profile drops that line. |

   Nothing else is: input database and schema reach dbt as `--vars` from the
   runtime overlay (`scripts/run_dbt.sh`, `MSSP_DEV_DATABASE`,
   `MSSP_PROD_DATABASE`, `MSSP_INPUT_SCHEMA`), so `dbt_project.yml`, models,
   macros, seeds and scripts stay canonical. `FAIL` lists the canonical paths
   the fork changed; hoist those changes into this repository with a PR and
   validate the next release that carries them.

3. **Build and deploy the fork's merge commit** as usual. `build_release_image.sh`
   requires `HEAD` to equal `RELEASE_REF`, which defaults to `origin/main`
   (the fork's `main`):

   ```bash
   uv run --frozen scripts/build_release_image.sh <registry>/<repository> <release-id>
   ```

   Pin `CONNECTOR_IMAGE` to the `image_reference` in
   `release-metadata/<release-id>.json` (a `repository@sha256:` digest) in the
   pipeline overlay, run the dev sequence, and post the conformance output with
   the run's results in the pipeline's `Validate vX.Y.Z (<client>)` issue, as
   in the pipeline document.

## Project Notes

- Staging models are configured as views in `dbt_project.yml`.
- The project includes adapter-dispatched macros in `macros/` for safer cross-database casting. `cast_numeric_or_null` and `cast_year_or_null` return NULL instead of raising when a source value is not a number or not a four-digit year, which the benchmark workbooks require because every worksheet cell — figures, `-` markers and free text alike — arrives in one text column.
- Several project vars are already defined: `claims_enabled`, `cms_alr_connector`, `provider_attribution_enabled` and `mssp_risk_score_cap`. `integration_tests/dbt_project.yml` is the commented inventory of every var the connector and its packages read.
- Intermediate models and final models are configured as tables in `dbt_project.yml`.
- `macros/to_double.sql` and `macros/safe_divide.sql` exist for the final layer.
  The benchmark calculation is a chain of ratios and products over cells Excel
  stores as doubles, and doing that arithmetic in `numeric(38,24)` goes wrong
  both ways: the products overflow — DuckDB raises `Out of Range Error: Needed
  scale 48`, Snowflake truncates to its 38-digit cap — and the quotients come
  back at a scale derived from the operands rather than from the value, so
  Snowflake's `2 / 3` carries six fractional digits. `safe_divide` also returns
  NULL on a zero or NULL denominator rather than raising, which the preliminary
  delivery and CMS's `'-'` marker both require.
- `seeds/mssp_enrollment_type.csv` maps the Medicare enrollment type labels CMS writes in the benchmark workbooks to canonical keys. The labels are inconsistent between report families and even between sheets of one workbook, so the mapping is seeded rather than hardcoded; matching is case-insensitive, and a label the seed does not cover is marked `unmapped` and fails a test rather than being dropped.

## Project Structure

```text
.
|-- models/
|   |-- final/
|   |   |-- benchmark/
|   |   |-- semantic_layer/
|   |   `-- settlement/
|   |-- intermediate/
|   |   |-- benchmark/
|   |   |-- member/
|   |   `-- settlement/
|   `-- staging/
|       |-- benchmark/
|       |-- bnex/
|       |-- mcqm/
|       |-- mssp/
|       |-- participants/
|       |-- settlement/
|       `-- shadow_bundles/
|-- integration_tests/   # local DuckDB + CI harness, synthetic fixtures
|-- macros/
|-- scripts/
|-- seeds/
|-- tests/
`-- dbt_project.yml
```
