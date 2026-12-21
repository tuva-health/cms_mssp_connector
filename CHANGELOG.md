# Changelog

All notable changes to `cms_mssp_connector` are recorded here.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.2.0] - 2026-12-20

This release reads the PY2027 initial assignment list report through
cms_alr_connector v1.3.0 and requires cms_mssp_pipeline v0.6.0, which loads
it (workbook contract 1.3.0, unchanged). medicare_cclf_connector stays at
v1.0.4. Release the two together.

### Changed

- The PY2027 initial assignment list report is recognised. From PY2027 CMS
  names the ALR table CSVs `HALR.<ACO>.Y<yyyy>_1-<n>.csv` and ships them in
  a plain `Y<yyyy>_ALR/` folder of the HASSGN bundle. `cms_alr_connector`
  moves to `v1.3.0`, which classifies that name as the performance year's
  initial assignment, and the ALR fixtures in
  `integration_tests/seeds/alr_cclf/` are copied again from it: they add one
  such delivery. Loading the folder needs the cms_mssp_pipeline release that
  reads it. No model in this connector changes: `int_member_month_risk`
  already leaves an initial assignment's months unpinned.
- **Breaking:** the project needs Python 3.11 or newer (`requires-python`
  and `.python-version`), and the image is built on a digest-pinned
  `python:3.11.18-slim-bookworm` with the Debian snapshot moved to
  2026-11-24 to match it; `git` stays at `1:2.39.5-0+deb12u3`. A client fork
  that builds its image from this Dockerfile needs no change; one that runs
  `uv sync` on Python 3.10 must move to 3.11.
- Security updates to the locked Python dependencies. `dbt-core` moves to
  1.11.17 and `dbt-snowflake` to 1.12.6, which brings
  `snowflake-connector-python` 5.4.0 (from 4.7.2). The 5.x driver no longer
  installs `filelock`, `keyring`, `boto3` or `pyjwt`, so those leave the
  lock. `certifi`, `msgpack`, `opentelemetry-api`, `sqlparse` and `urllib3`
  move to patched releases. `requirements.txt` carries the same pins.

### Fixed

- `fct_projected_benchmark_by_enrollment_type` reads `[A]` (the AEXPU BY3
  national assignable FFS per capita) from the latest AEXPU delivery at or
  before the benchmark delivery when the benchmark delivery has none of its
  own. CMS ships the final historical benchmark as the BNMRK workbook alone,
  so every pairing with the final found no `[A]` and was `IS_CALCULABLE =
  false`; `fct_projected_savings_current` and `fact_benchmark_aco_quarter`
  then had no current projection once the final arrived. A delivery that
  carries its own AEXPU still reads only that one, and
  `ANNUAL_EXPENDITURE_SUBMISSION_ID` names the workbook used.
  `assert_annual_expenditures_share_the_benchmark_delivery` now warns only
  when no AEXPU BY3 workbook exists at or before a benchmark delivery.

## [1.1.1] - 2026-12-02

This release runs medicare_cclf_connector v1.0.4 through cms_alr_connector
v1.2.1 and still requires cms_mssp_pipeline v0.5.0 (workbook contract 1.3.0);
the CCLF and ALR tables it reads are unchanged. This connector's own models
are unchanged. The CCLF changes reach the Tuva Input Layer, so read them
before upgrading.

**Upgrade check:** `eligibility.race` now carries Tuva race terminology
values. `'black'` becomes `'black or african american'`, `'other'` and
`'hispanic'` become `'other race'`, and `'north american native'` becomes
`'american indian or alaska native'`. Update any filter, mapping or report
that matches the old values. `'hispanic'` has no value of its own any more.

### Changed

- `cms_alr_connector` moves to `v1.2.1`, which only moves its
  `medicare_cclf_connector` pin. The harness's ALR and CCLF seeds are
  unchanged at the new tag.
- Through `cms_alr_connector` `v1.2.1`, `medicare_cclf_connector` moves to
  `v1.0.4`:
  - `eligibility.race` maps the CCLF8 and ALR race codes to Tuva race
    terminology descriptions (see the upgrade check above). Before, every
    beneficiary whose race was not white, asian or unknown failed Tuva's
    `race_invalid` data quality check.
  - Institutional `medical_claim.billing_npi` carries CCLF1
    `CLM_BLG_PRVDR_NPI_NUM` (was null on every institutional row).
  - Part A `diagnosis_code_1`-`25` and `diagnosis_poa_1`-`25` come from the
    CCLF4 `'D'` (diagnosis) rows only, numbered in sequence order without
    gaps. External cause codes (`'E'` and `'1'` rows) can no longer
    overwrite a diagnosis that shares their sequence number, the principal
    one included. Deliveries with only `'D'` rows and no gaps are unchanged;
    where they differ, Tuva outputs built from Part A diagnoses, such as
    CMS-HCC and chronic conditions, can change.

### Fixed

- The settlement tests compare figures in double precision on DuckDB.
  `settlement_values_differ` cast both sides to `dbt.type_float()`, which is
  the 4-byte REAL on DuckDB, so `assert_settlement_cross_table_identities` and
  `assert_facts_carry_the_settlement_beside_the_projection` passed figures
  that differ by as much as 8 in 139,200,000, far more than the one part in
  a billion they state, and could fail two figures that agree to float
  rounding. It now casts with `to_double`, as the models do;
  other adapters are unchanged. The new singular test
  `assert_settlement_values_differ_at_double_precision` fails on the old
  macro.

## [1.1.0] - 2026-11-25

This release requires cms_mssp_pipeline v0.5.0, which writes the STLMT
tables at workbook contract 1.3.0. It runs medicare_cclf_connector v1.0.3
through cms_alr_connector v1.2.0. Release the two together. Two changes
below are marked **Breaking**; read them before upgrading.

**Upgrade check:** cms_alr_connector v1.2.0 adds the test
`alr_file_without_file_parameters`, which errors by default. It names any ALR
file in your store with no `mssp_file_parameters` row; benchmark AALRs are
exempt. Before v1.2.0, such a file silently produced NULL months and repeated
rows. If your build fails on it, either add a `mssp_file_parameters` row for
the named file (when its months should count), or set the test to warn in
your project's `dbt_project.yml` to build anyway; the test still lists the
file:

```yaml
data_tests:
  cms_aalr_connector:
    alr_file_without_file_parameters:
      +severity: warn
```

### Added

- `scripts/dbt-pipeline-e2e <pipeline-checkout> [dbt build args...]`, a
  development harness that runs cms_mssp_pipeline's synthetic end-to-end
  build in any pipeline checkout, loads its workbook-contract tables over
  this project's seeds in a database of its own, and runs `dbt build` on the
  selection given. See `integration_tests/README.md`.
- `fct_settlement`: CMS's final settled result for a performance year, one
  row per ACO and performance year, read from the final settlement (STLMT)
  workbook in its real CMS layout: Table 2 `[A]`-`[I]` per enrollment type
  (`[B]` split into BY3 and PY) and Table 3 `[A]`-`[UU]` (`[C]` and `[D]`
  per type). Every field has a meaningful name, documented with its CMS code
  and footnote meaning. Y/N flags and text results stay text. When the
  embargoed and unembargoed deliveries are both present, the unembargoed one
  is read.
- `fct_settlement_risk`: the settlement workbook's Table A1, one row per ACO,
  performance year and enrollment type, a column per letter (weight, BY3 and
  PY CMS-HCC scores, uncapped ratio, BY3 and PY demographic scores,
  demographic ratio, aggregate cap, final capped ratio), and the
  `Weighted Average` row as `ENROLLMENT_TYPE = 'weighted_average'`.
- `fct_settlement_historical_benchmark`: Table 1's per-enrollment-type rows
  by benchmark year, with `[L]` as `HISTORICAL_BENCHMARK`.
- `fct_settlement_renormalization`: Table A2's national mean CMS-HCC and
  demographic risk scores, per enrollment type, BY1-BY3 and PY.
- `stg_stlmt_table_1`, `stg_stlmt_table_2`, `stg_stlmt_table_3`,
  `stg_stlmt_table_a1`, `stg_stlmt_table_a2` and `int_settlement_values`
  beneath them. Each field is mapped to one cell by sheet, row code (Table
  A2's block), row kind, enrollment type and column
  (`macros/settlement_fields.sql`); CMS's en-dash blank is NULL and
  E-notation figures parse. New tests: `assert_settlement_cells_are_mapped`,
  `assert_settlement_fields_are_present` and
  `assert_settlement_cross_table_identities` (Table 2 `[C]` = A1 `[I]`,
  Table 2 `[A]` = Table 1 `[L]`, Table 3 `[D]` = Table 2 `[H]`, Table 3
  `[F]` = Table 2 `[I]`, `[MM]` = `[HH]` - `[KK]`).
  **Breaking:** the connector now reads five STLMT relations
  (`stlmt_table_1`, `stlmt_table_2`, `stlmt_table_3`, `stlmt_table_a1`,
  `stlmt_table_a2`) in their real-layout schema, and `workbook_contract` is
  pinned to cms_mssp_pipeline's workbook contract 1.3.0. The staging views
  fail to build against a pipeline release that does not write those tables
  and columns; release with a pipeline that does.


- `fact_benchmark_aco_quarter.PY_RISK_SCORE_BASIS`: what the PY scores
  behind the risk ratios are, from the score source. In-year it is
  `by3_year_scores`: the quarterly and initial lists' type score columns
  hold the most recent payment year's score, the BY3 year's mid-PY, so the
  ratio projects a flat score trend. `performance_year_scores` for a year
  scored from monthly columns, `mixed` for both. The README explains why.

- Settled-year risk ratios from the settlement population (TUVA-162,
  method M-SETTLE). Reads `aalr_settlement_population` from
  `cms_alr_connector` `v1.2.0`.
  - `int_settlement_member_month_risk`: the settlement AALR's eligible
    person-months, typed by EnrollFlag, with the month's own score as
    printed and the demographic score of its type.
  - `int_settlement_risk_ratio`: Table A1 [A]-[I] per type computed from
    them, with BY3 [B]/[E] from the settlement workbook's A1 and the weights'
    benchmark from its Table 1 [L]. [I] is CMS's per-type clip: when the
    weighted [D] exceeds [H] (weighted [G] + 0.03), a type above [H] is set
    to [H] and a type at or below it keeps its [D] (specifications section
    3.2.4.2, 87 FR 69935).
  - `fact_benchmark_aco_quarter`: `SETTLEMENT_*` columns per type (weight,
    PY score, ratio, PY demographic score, demographic ratio, final ratio)
    and the aggregate ratio, demographic ratio, cap and binding flag, beside
    the projection.
  - `fact_benchmark_aco_quarter` adds its five sums over the enrollment
    types (the weight total, the weighted ratio and growth, and the two
    risk-adjusted benchmarks) as four named terms in a fixed order, as
    `fct_projected_savings` adds `[P]`, instead of with `sum()`. The
    aggregate no longer depends on the physical order of its input rows.
  - `fact_member_month_benchmark`: `SETTLEMENT_ENROLLMENT_TYPE`,
    `SETTLEMENT_RISK_SCORE`, `SETTLEMENT_RISK_RATIO` and
    `SETTLEMENT_FINAL_RISK_RATIO`.
  - `assert_settlement_risk_reproduces_table_a1` (warn): the ACO fact's
    settlement columns against the workbook's A1, relative 1e-4.
  - `assert_member_month_settlement_agrees_with_aco_settlement`: the member
    fact's settlement [I], and its mean score where it covers every scored
    settlement month, against the ACO fact's.
- Settled years beside the projection (TUVA-160). Every savings and
  benchmark fact gains `IS_SETTLED`, true when `fct_settlement` has a row for
  the ACO and performance year, and `SETTLEMENT_*` columns copied from it,
  NULL in an open year. The projection columns are unchanged, and an open
  year's rows are identical to before. The README's "Settled and projected
  years" records the decision and the columns per fact.
  - `fct_projected_savings`, `fct_projected_savings_current`,
    `fact_benchmark_aco_quarter`: `SETTLEMENT_SUBMISSION_ID`,
    `SETTLEMENT_UPDATED_BENCHMARK`, `SETTLEMENT_PER_CAPITA_EXPENDITURE`,
    `SETTLEMENT_TOTAL_SAVINGS`, `SETTLEMENT_TOTAL_LOSSES`,
    `SETTLEMENT_MINIMUM_SAVINGS_RATE`,
    `SETTLEMENT_SAVINGS_OR_LOSSES_REALIZED`, `SETTLEMENT_FINAL_SHARING_RATE`,
    `SETTLEMENT_SHARED_SAVINGS`, `SETTLEMENT_EARNED_PERFORMANCE_PAYMENT`,
    `SETTLEMENT_NET_EARNED_PERFORMANCE_PAYMENT`,
    `SETTLEMENT_PAYMENT_DUE_TO_CMS`.
  - `fct_projected_benchmark_by_enrollment_type` and its `_current`
    version: `SETTLEMENT_SUBMISSION_ID`, and at the row's type
    `SETTLEMENT_UPDATED_BENCHMARK`, `SETTLEMENT_BENEFICIARY_PROPORTION` and
    `SETTLEMENT_PER_CAPITA_EXPENDITURE`.
  - `fact_member_month_benchmark`: `SETTLEMENT_SUBMISSION_ID`,
    `SETTLEMENT_FLAT_BENCHMARK_PMPM` and
    `SETTLEMENT_ENROLLMENT_TYPE_BENCHMARK_PMPM`.
  - `fct_projected_savings`, `fct_projected_savings_current`,
    `fact_benchmark_aco_quarter`: `SETTLEMENT_SAVINGS_PERCENTAGE`, the
    projected savings percentage's formula on the settled figures
    (`(T2 [I] - T3 [E]) / T2 [I]`), and
    `SETTLEMENT_SAVINGS_PERCENTAGE_DIFFERENCE`, settled minus the row's
    `PROJECTED_SAVINGS_PERCENTAGE`, on every quarter (and, in
    `fct_projected_savings`, every delivery) row of a settled year: how far
    off each quarterly report was from the final.
  - `fact_benchmark_aco_quarter`: CMS's printed Table A1 beside each
    quarter's projected risk ratios, `SETTLEMENT_UNCAPPED_RISK_RATIO_<TYPE>`
    (`[D]`) and `SETTLEMENT_WEIGHTED_UNCAPPED_RISK_RATIO` (sum of
    `[A]` x `[D]`), each with a `_DIFFERENCE` column (settled minus
    `RISK_RATIO_<TYPE>` or `AGGREGATE_RISK_RATIO`). No capped difference:
    the projection's `RISK_RATIO_CLIPPED_<TYPE>` clip at a flat 1 + cap,
    without the demographic growth in A1 `[H]`, so it would measure the
    cap level, not projection error. New warn test
    `assert_settlement_weighted_average_risk_ratio_is_the_weighted_sum`
    checks the sum against A1's printed Weighted Average `[D]`.
  - `assert_facts_carry_the_settlement_beside_the_projection`: every fact's
    settlement columns against `fct_settlement`, and NULL in open years;
    on the ACO-level facts, each row's settled savings percentage and its
    difference from the row's own projection; on `fact_benchmark_aco_quarter`,
    each quarter's A1 ratios and their differences.
- `alr_mbi_to_person` and `enroll_flag_type`: the ALR MBI-to-person
  crosswalk and the EnrollFlag-to-type mapping as macros, shared by
  `int_member_month_risk` and the settlement member-months.

### Changed

- `cms_alr_connector` moves to `v1.2.0` (TUVA-152, TUVA-113, TUVA-164), which
  adds `aalr_settlement_population` for the settlement risk models. A
  settlement AALR never governs a month, so `enrollment` and the member-month
  facts don't change on deliveries v1.1.1 already covered. Benchmark AALRs with
  no `mssp_file_parameters` row now cover their calendar year, and any other
  unmatched ALR file fails cms_alr_connector's new
  `alr_file_without_file_parameters` test (set it to warn to build anyway).
  The harness's ALR and CCLF seeds are copied again at the tag (settlement
  AALRs A15/A16, benchmark AALR A17, unmatchable file A18). The test is set to
  `warn` in `integration_tests`, as in that connector's own project, because
  A18 is deliberate.
- Through `cms_alr_connector` `v1.2.0`, `medicare_cclf_connector` moves to
  `v1.0.3`: `medical_claim.file_date` on Part A rows and
  `pharmacy_claim.file_date` carry the delivery's `FILE_DATE` (were null), and
  `medical_claim.ingest_datetime` is a timestamp (was a string). Fully refresh
  incremental or snapshotted tables built from `medical_claim`.
- **Breaking:** `int_member_month_risk` types a member-month by its ALR
  EnrollFlag first, then the type score column, then the eligibility codes
  (was score column first). CMS types a person-month by its EnrollFlag; a quarterly or initial
  list's score column carries the type of the payment year it was scored
  in, which can differ. `ENROLLMENT_TYPE_SOURCE` is
  `assignment_list_enroll_flag` on those months, and the type, the
  type-level PY means and ratios in `fact_benchmark_aco_quarter`, and the
  type rates in `fact_member_month_benchmark` move with it. The singular
  test `assert_new_enrollee_rows_carry_their_score_column_type` is removed:
  a new enrollee is typed by its flag like any other month.
- **Renamed from the first, unreleased settlement build** (no migration: it
  never shipped). The coded names are gone. Table 2: `T2_A_<TYPE>` →
  `HISTORICAL_BENCHMARK_<TYPE>`, `T2_B_<TYPE>` → `BY3_CMS_HCC_RISK_SCORE_<TYPE>`
  and `PY_CMS_HCC_RISK_SCORE_<TYPE>`, `T2_C_<TYPE>` → `CAPPED_RISK_RATIO_<TYPE>`,
  `T2_D_<TYPE>` → `RISK_ADJUSTED_HISTORICAL_BENCHMARK_<TYPE>`, `T2_E_<TYPE>` →
  `NATIONAL_REGIONAL_UPDATE_FACTOR_<TYPE>`, `T2_F_<TYPE>` →
  `THREE_WAY_UPDATE_FACTOR_<TYPE>`, `T2_G_<TYPE>` → `UPDATED_BENCHMARK_<TYPE>`,
  `T2_H_<TYPE>` → `UPDATED_BENCHMARK_BENEFICIARY_PROPORTION_<TYPE>`. Table 3:
  `T3_G` → `TOTAL_EXPENDITURES`, `T3_H` → `TOTAL_BENCHMARK_EXPENDITURES`,
  `T3_I` → `BENCHMARK_MINUS_EXPENDITURES`, `T3_J` → `TOTAL_SAVINGS`, `T3_L`
  → `MINIMUM_SAVINGS_RATE`, `T3_N` → `MINIMUM_SAVINGS_AMOUNT`, `T3_X` →
  `MAXIMUM_SHARING_RATE`, `T3_Y` → `QUALITY_SCORE`, `T3_Z` →
  `MET_QUALITY_STANDARD`, `T3_AA` → `MET_ALTERNATIVE_QUALITY_STANDARD`,
  `T3_BB` → `MET_LOW_REVENUE_SHARING_CRITERIA`, `T3_CC` →
  `FINAL_SHARING_RATE`, `T3_EE` → `SHARED_SAVINGS`, `T3_FF` →
  `SHARED_SAVINGS_CAP`, `T3_GG` → `SEQUESTRATION_ADJUSTMENT`, `T3_HH` →
  `EARNED_PERFORMANCE_PAYMENT`, `T3_II` → `APPLICABLE_PAYMENT`, `T3_JJ` →
  `MAXIMUM_AIP_RECOUPMENT`, `T3_KK` → `AIP_RECOUPMENT`, `T3_LL` →
  `AIP_STILL_OWED`, `T3_MM` → `NET_EARNED_PERFORMANCE_PAYMENT`.
  `T3_BB` and `T3_II` are now text (`[BB]` is the Y/N low-revenue criteria
  flag, `[II]` a text result). `SAVINGS_REALIZED` → `SAVINGS_OR_LOSSES_REALIZED`.
  `PERSON_YEARS_<TYPE>` is removed: Table 3 `[B]` is a single value.
  `fct_settlement_risk` is wide (one row per type) instead of one row per
  section, so `SECTION_CODE`, `SECTION_LABEL`, `BY3_VALUE`, `PY_VALUE` and
  their `_TEXT` columns are gone.

### Fixed

- `int_expenditures_annual` leaves out the AEXPU workbook from a final
  settlement bundle. cms_mssp_pipeline gives that workbook a submission of its
  own (`SUBMISSION_ID` starting `STLMT.`, workbook contract 1.1.0), where it
  ranked first for the performance year and counted itself `BY3`. A
  performance year then had two latest `BY3` workbooks. The new singular test
  `assert_one_latest_workbook_per_benchmark_year_label` fails on that shape.

## [1.0.1] - 2026-11-20

The first published release of the 1.0 line. `v1.0.0` was tagged, but its
release build failed on the fix below, so no v1.0.0 release or image exists.
v1.0.1 carries everything under [1.0.0] plus this fix. Like v1.0.0, it
requires cms_mssp_pipeline v0.4.0; release the two together.

### Fixed

- `scripts/build_image.sh`, which `scripts/build_release_image.sh` and the
  release workflow call, builds on Docker 29 with buildx 0.38. That buildx no
  longer reports the image's config digest for a build loaded into the local
  image store, and the script refused every build for the missing digest. It
  now reads the digest from the image's manifest in `docker save`.

## [1.0.0] - 2026-11-16

Tagged, never released: use v1.0.1.

This release requires cms_mssp_pipeline v0.4.0, which writes the raw tables
under the names medicare_cclf_connector v1.0.2 reads. It runs
medicare_cclf_connector v1.0.2 through cms_alr_connector v1.1.1. Release the
two together.

### Added

- A data test, `assert_assigned_member_months_are_typed`, that fails if an
  assigned member-month has no enrollment type (TUVA-138).
- `integration_tests/`, a dbt project that builds the connector and
  everything under it on local DuckDB from synthetic fixture seeds, with no
  credentials, and `scripts/dbt-local` to run it (TUVA-124). The seeds are
  `cms_alr_connector` v1.0.0's synthetic ALR and CCLF fixtures,
  CMS-consistent synthetic benchmark workbooks with BEUR and BNEX rows for the
  same beneficiaries (TUVA-126), and header-only tables for the other MSSP
  sources. The benchmark path produces real projected savings, ACO-quarter and
  member-month benchmark output in this build, and every test runs at its own
  severity with no warnings. `integration_tests` appends its synthetic ACO's
  row to `mssp_aco_agreement` with a seed post-hook; the shipped seed is
  unchanged. Each checkout builds into its own DuckDB file,
  `integration_tests/target/cms_mssp_connector_ci.duckdb`, so worktrees can
  build at the same time; `DBT_DUCKDB_PATH` overrides it with any path. A
  file with another stem must be attached as `cms_mssp_connector_ci` to
  read its views outside dbt (TUVA-133).
- Unit tests pinning the risk-score cap with every enrollment type scored,
  binding and not binding, and the capped member-month rates reconciling to
  the ACO benchmark (TUVA-126).
- Tuva's CMS chronic conditions package, `tuva-health/cms_chronic_conditions`
  `v1.0.0` (TUVA-137). Builds now produce
  `chronic_conditions.cms_chronic_conditions_long` and
  `chronic_conditions.cms_chronic_conditions_wide`, Tuva 1.0's replacement
  for the chronic conditions that semantic layer 1.0 dropped with
  `dim_condition` and `fact_member_condition_bridge`.
  `scripts/verify_manifest.py` requires both in `chronic_conditions`.
- The `dbt build / duckdb` CI job, which runs that build on every pull
  request to `main` without secrets. It installs DuckDB's `httpfs` extension
  in a setup step, cached per DuckDB version, and turns off DuckDB's
  extension auto-install, so the build never downloads an extension
  (TUVA-133).
- `MEMBER_MONTH_ID` on `fact_member_month_benchmark`, passed through from
  the semantic layer's `fact_member_months` (TUVA-127). It is the fact's key:
  the `not_null`, `unique` and relationships tests and the one-to-one test
  against `fact_member_months` now use it. Join the two facts on it.
- Scenario unit tests and a README section for the rule that decides which
  member-months count as assigned (TUVA-127, decision D1). The rule is
  unchanged. It differs from `cms_alr_connector` v1.0.0's governing-file rule
  on purpose. With a complete file history the two agree. While a
  benchmark-year file or the year's own Q4 list is missing, ALR governs some
  months from a file that reports another year. Those months are
  member-months in Tuva Core but `IS_ASSIGNED = false` with a NULL score
  here.

### Changed

- **Breaking:** `int_member_month_risk` types a member-month from the
  assignment list's monthly enrollment flag (ALR Table 1-1 `EnrollFlag`:
  1 ESRD, 2 disabled, 3 aged/dual, 4 aged/non-dual) when the month has no
  type score column (TUVA-138). The order is now type score column,
  enrollment flag, eligibility codes, else NULL. The BEUR person-year
  fractions are removed from typing. `ENROLLMENT_TYPE_SOURCE` reports
  `assignment_list_enroll_flag` where it reported
  `beur_person_year_fraction`, and `fact_member_month_benchmark` passes the
  new value through. A month only another performance year's delivery
  covers stays unassigned but takes that row's flag; on those rows
  `ENROLLMENT_TYPE_BENCHMARK_PMPM` and `VARIANCE_TO_ENROLLMENT_TYPE` follow
  the new type. Assigned-month aggregates are unaffected.
- `cms_alr_connector` moves to `v1.1.1` (TUVA-150). `v1.1.0` publishes the
  flag as `enrollment.enroll_flag`, and the harness's ALR and CCLF seeds are
  copied again from it; `v1.1.1` only moves its CCLF pin, and its seeds are
  byte-identical. They add assigned disabled and aged/dual beneficiaries
  (TUVA-134), so the risk-score cap is populated and binds in the harness
  build. The workbook and BEUR fixtures are regenerated from them with
  `cclf-synth generate-mssp`.
- Through `cms_alr_connector` `v1.1.1`, `medicare_cclf_connector` moves to
  `v1.0.2` (TUVA-138, TUVA-149). `v1.0.1` and `v1.0.2` fix bugs that change
  Tuva outputs:
  - `dual_status_code` comes from CCLF8, so full and partial duals are no
    longer scored as non-dual by Tuva's CMS-HCC (their scores rise);
  - Part A revenue center lines join on the header's `PRVDR_OSCAR_NUM`, so
    claims whose billing CCN differs keep their lines;
  - institutional procedure codes are typed ICD-10-PCS / ICD-9-PCS;
  - physician lines with no denial code are kept;
  - Part B final claim lines carry their own paid and allowed amounts, not
    the netted difference, when the original claim is not in the loaded
    files;
  - a placeholder or blank discharge status gives a NULL
    `discharge_disposition_code` (was `0~` or `00`);
  - a zero-filled DRG gives a NULL `drg_code` (was `000`), which clears
    `drg_code_invalid` on non-inpatient Part A lines.

  CMS's own figures that this connector reads from the assignment list and
  the MSSP workbooks are unaffected.
- **Breaking:** the package stack moves to Tuva 1.0 (TUVA-124).
  `cms_alr_connector` is pinned to `v1.0.0` (from commit `24302c5`), which
  brings `medicare_cclf_connector` `v1.0.0` and Tuva Core `v1.0.0`
  (`tuva-health/tuva-core`, replacing the `the_tuva_project` repository at
  v0.17.2). `packages.yml` also declares Tuva Core and the semantic-layer
  stack, all at `v1.0.0`: `semantic_layer`, `ahrq_quality_indicators`,
  `ccsr`, `cms_hcc`, `nyu_ed_classification` and `quality_measures`. The
  regenerated lock no longer has `elementary`, `dbt_expectations` or
  `dbt_date`. A client project that installs this connector must set the
  `require_ref_searches_node_package_before_root` flag, which
  `dbt_project.yml` now sets.
- **Breaking:** the Tuva semantic layer comes from the separate
  `semantic_layer` package, and its build contract is 19 outputs, down from
  22. Semantic layer 1.0 dropped `dim_condition`, `fact_expected_values` and
  `fact_member_condition_bridge`, so those tables are no longer built.
  `scripts/verify_manifest.py` now expects the unique ids
  `model.semantic_layer.semantic_layer__*`. `fact_member_month_benchmark`
  reads `semantic_layer__fact_member_months` from that package, and
  `int_member_month_risk` uses Tuva 1.0's `core__member_month` spine
  (renamed from `core__member_months`).
- dbt-core is unchanged at 1.11.14, so no action is needed. It is not the
  1.10.20 that `cms_alr_connector` and `medicare_cclf_connector` pin:
  dbt-core 1.10.20 requires sqlparse below 0.5.5, which would drop this
  project's `sqlparse>=0.6.0` security floor.

### Fixed

- `stg_excluded_beneficiary_mbi_xref` now carries
  `PREVIOUS_IDENTIFIER_EFFECTIVE_DATE` and
  `PREVIOUS_IDENTIFIER_OBSOLETE_DATE` as dates. The crosswalk is a
  fixed-width file and `cms_mssp_pipeline` writes both as eight-digit
  `YYYYMMDD` text; the model named that layout, but `try_to_cast_date`'s
  DuckDB and Snowflake branches ignored the layout and cast the text as the
  adapter's default date, which accepts neither, so both columns were NULL
  on every row. The two branches now read the layout they are given —
  `YYYYMMDD`, `MM/DD/YYYY` and `YYYY-MM-DD HH:MI:SS` — behind the same
  whole-value shape check the Postgres branch applies, so a fragment or an
  impossible day is NULL rather than read leniently; the default
  `YYYY-MM-DD` reading of `FILE_DATE` is unchanged. A unit test on the
  staging model pins the layout.
- `int_member_month_risk` splits an aged member-month typed from the Tuva
  eligibility codes into aged/dual and aged/non-dual on the four dual status
  codes the Shared Savings Program counts as dual eligible — 01 QMB, 02
  QMB-plus, 04 SLMB-plus and 08 other full-benefit dual — instead of every
  code from 01 to 08. The partial-benefit codes 03 SLMB-only, 05 QDWI and
  06 QI, which CMS types as aged/non-dual, were typed `aged_dual` and took
  the aged/dual benchmark rate in `fact_member_month_benchmark`. Only the
  `eligibility_codes` step changes; the assignment list's score column and
  enrollment flag are CMS's own typing and were already right.
- Member-months on the 2022-2024 assignment-list layout, which has no type
  columns, now carry CMS's monthly enrollment type (TUVA-138). On
  assignment-list-only months, including the 2022 and 2023 benchmark
  years, there was no status code to fall back on, so every member landed
  in an aged type and those years had no ESRD or disabled members.
- `stg_beneficiary_exclusions`, `stg_excluded_beneficiary_mbi_xref` and the
  five `stg_mcqm_*` views read `FILE_DATE` as text before `try_to_cast_date`,
  as the workbook staging views already did. `cms_mssp_pipeline` writes
  `FILE_DATE` as a DATE for those families, and Snowflake's `TRY_CAST`
  accepts string input only, so creating the seven views there failed on
  that column; the DuckDB harness loads every fixture column as text and
  did not reach the case. The dates the views carry are unchanged.
- `fact_member_month_benchmark`'s four `VARIANCE_TO_*` columns compare the
  member's medical paid amount with the rates, not total paid. The benchmark
  is set on per capita Parts A and B fee-for-service expenditures (42 CFR
  425.652(a)), and total paid includes Part D pharmacy spend, so every
  member-month with a pharmacy claim showed a variance too high by its
  pharmacy paid amount. The fact gains `MEDICAL_PAID`, passed through from
  `fact_member_months.medical_paid`, and keeps `TOTAL_PAID` unchanged.
  Member-months without pharmacy spend keep their variances.
### Deprecated

- `MEMBER_MONTH_SK` on `fact_member_month_benchmark` (TUVA-127). It is still
  populated, but semantic layer 1.0 no longer guarantees it unique: a
  person-month with more than one payer or plan has one row per coverage,
  all with the same key. Its relationships test is dropped, and its `unique`
  test now warns instead of failing.

### Removed

- **Breaking:** the `stg_claims_benefit_enhancement_and_demonstration_code_file_cclfa`
  and `stg_cclfb_claims_benefit_enhancement_and_demonstration_code_file_cclfb`
  staging models and their two sources. Nothing read them, and their casts
  followed the pipeline's CCLFB layout, which is not CCLF IP v43.
  `medicare_cclf_connector` v1.0.0 reads Part A and Part B demonstration
  codes from its own `parta_demo_codes` and `partb_demo_codes` sources. The
  MSSP output contract is 20 staging outputs, down from 22.
- The `demo_data_only` and `semantic_layer_enabled` vars, which nothing
  reads any more.

## [0.3.0] - 2026-10-08

### Added

- Tag-triggered release workflow (`.github/workflows/release.yml`, TUVA-68).
  A `v*` tag on `main` whose version matches `pyproject.toml` and has a
  CHANGELOG section is built with `scripts/build_image.sh` against the
  placeholder profile and rebuilt on a second runner. A GitHub pre-release is
  then created with the CHANGELOG section, the workbook contract version, the
  image digests, the rebuild verdict, and the release metadata. No image is
  pushed anywhere. Any trigger other than a tag push is a dry run. The
  workbook contract the models read is pinned in `pyproject.toml`
  (`[tool.cms_mssp_connector] workbook_contract`), and
  `scripts/create_release_metadata.py release --local-image` reads the baked
  metadata from an image that was built but not pushed.
- README *Consuming a release in a client fork* and
  `scripts/check_release_conformance.sh` (TUVA-69): merge the tag through
  `upstream-sync/*`, prove with git that the fork's commit contains the tag
  and differs only in `config/profiles.yml` and `.gitignore`, then build and
  deploy the fork's own commit and pin `CONNECTOR_IMAGE`; the full loop is in
  `cms_mssp_pipeline` `docs/client-release-consumption.md`.
- The Tuva semantic layer is part of the build contract. `dbt_project.yml`
  sets `semantic_layer_enabled: true`, so the `build` phase materialises the
  22 semantic layer facts and dimensions (with their staging models and
  value-set seeds) in the `semantic_layer` schema, and
  `scripts/verify_manifest.py` requires each of them to be enabled and placed
  there. Before this the connector never set the var, so the schema was a
  stale artifact of an earlier run with an empty member-months fact
  (TUVA-71).
- Current-projection models `fct_projected_benchmark_by_enrollment_type_current`
  and `fct_projected_savings_current` in `input_layer`: the two benchmark facts
  filtered to the latest calculable benchmark delivery, one row per ACO,
  performance year, quarter (and enrollment type), with the projected updated
  benchmark and the ACO's expenditure also expressed per member per month.
  They are the default read path; the full-grain facts remain for
  reconciliation against a particular delivery. The manifest verifier checks
  their placement, and unit tests pin the filter and the division (TUVA-72).
- `int_benchmark_risk_scores`: the benchmark-year half of the risk adjustment
  story, typed. BNMRK Table 1 sections [C] (the ACO's renormalised CMS-HCC
  risk score) and [D] (its ratio to BY3) joined to BNMRK Table 4 (the
  national assignable FFS mean score the renormalisation divides by), one row
  per delivery, enrollment type and benchmark year, ranked and flagged like
  the other intermediate benchmark models. Tests assert the full four-by-three
  grid on every latest delivery, that [D] is 1 at BY3, and that Table 4 is
  bound to its own sheet by magnitude; a warning reports a workbook carrying
  only one of the two sheets (TUVA-73).
- `int_member_month_risk`: one row per Tuva person, data source and month
  carrying the MSSP enrollment type and the CMS prospective HCC risk score
  from the assignment list, with the source of each, the new-enrollee and
  assigned flags, and the MBI crosswalk step that joined the assignment list
  to the Tuva person id. Assignment is pinned to one delivery per calendar
  year, the earliest package that reports the year, so a later package's
  prospective-assignment window and benchmark-year re-deliveries never count
  as assignment for those months (TUVA-74).
- `fact_member_month_benchmark` in `semantic_layer`: the benchmark applied to
  every member-month, keyed on the same `MEMBER_MONTH_SK` as the Tuva
  `fact_member_months` for a one-to-one join. Three rates per member per
  month — flat (`[P] / 12`), by enrollment type (`[M] / 12` for the member's
  type) and risk-adjusted, uncapped (the type rate times the member's CMS
  prospective HCC score over the BY3 `[C]` for the type) — with the
  enrollment type, score and source, the BY3 score, the risk ratio, actual
  total paid and the variance to each rate. One projection serves each
  performance year, by default its latest calculable quarter on the latest
  delivery, and its period and submission ids are carried on every row. A
  member with no score gets a NULL risk-adjusted rate and a populated flag;
  a member-month in a year with no calculable projection keeps its row with
  NULL rates. The manifest verifier requires the fact in `semantic_layer`; a
  unit test pins the three rates, and singular tests assert the one-to-one
  join, the per-year-per-type reconciliation of the risk-adjusted rate, and
  (warn) the flat rate against the quarterly report's person years and one
  ACO per performance year (TUVA-75).
- `fact_benchmark_aco_quarter` in `semantic_layer`: one row per ACO,
  performance year and reported quarter on the latest calculable delivery,
  with the benchmark and expenditure PMPM, projected savings percentage,
  estimated MSR and basis, savings status, and the risk adjustment block —
  the per-type PY-to-BY3 risk ratio (assignment-list PY mean over BY3
  `[C]`), the aggregate ratio weighted by person years times historical
  benchmark expenditure per 42 CFR 425.605(a)(1)(ii)(C), the cap bound
  `1 + mssp_risk_score_cap` (new project variable, default `0.03`), the cap
  factor `bound / R` where the aggregate exceeds the bound and 1 otherwise
  — one-sided per 42 CFR 425.605(a)(1)(ii), so a decrease in the aggregate
  ratio passes through uncapped — an `IS_CAP_BINDING` flag, and the risk-adjusted ACO benchmark
  (`Σ enrollment proportion x [M] x ratio x factor`, annual and PMPM). The
  cap is applied at the aggregate and rescales every type by the one
  factor, so relative risk between members is preserved and the capped
  member total reconciles to the capped ACO benchmark. A scenario column set
  (`NATIONAL_GROWTH_PROJECTED`, `CAP_UPPER_BOUND_SCENARIO`,
  `CAP_FACTOR_SCENARIO`, `IS_CAP_BINDING_SCENARIO`) projects the growth term
  the regulation adds to the cap from the BNMRK Table 4 BY1-to-BY3 trend,
  compounded from the parameters sheet's BY3 calendar year; the flat cap is
  the default and the scenario is labelled a projection. The row serving
  `fact_member_month_benchmark` is flagged `IS_CURRENT_PROJECTION`. All
  figures are NULL-safe: a type without scored members leaves the aggregate,
  factor and capped columns NULL. The model docs cite the regulation and the
  CY 2023 PFS final rule (87 FR 69934-69946, 70238) and record where the
  model departs from them: the single-factor rescaling is a project
  convention. The manifest verifier requires the fact in `semantic_layer`; a
  unit test pins the aggregate, the cap above the bound, the pass-through
  below it, the no-cap case, the NULL cascade and the scenario; singular tests assert
  the capped member reconciliation and the projection agreement (TUVA-76).
- `fact_member_month_benchmark` gains `CAP_FACTOR`,
  `RISK_ADJUSTED_BENCHMARK_PMPM_CAPPED` (the uncapped risk-adjusted rate
  times the year's factor) and `VARIANCE_TO_RISK_ADJUSTED_CAPPED`, read off
  the ACO-quarter fact's current row for the same ACO and year (TUVA-76).
- `fact_benchmark_aco_quarter` carries CMS's method of applying the risk
  score cap beside the project's single factor: `RISK_RATIO_CLIPPED_<TYPE>`
  (each type's ratio clipped at `CAP_UPPER_BOUND` where the aggregate
  exceeds it and left as it is where it does not, per 42 CFR
  425.605(a)(1)(ii)(B) and Step 7 at 87 FR 69935), `RISK_ADJUSTED_BENCHMARK_CMS`
  with its `_PMPM` (`Σ enrollment proportion x [M] x clipped ratio`, the
  same inputs and NULL cascade as `RISK_ADJUSTED_BENCHMARK`), and
  `RISK_ADJUSTED_BENCHMARK_METHOD_DIFFERENCE` (CMS minus single-factor,
  exactly 0 wherever the cap does not bind). No existing column changes,
  and `fact_member_month_benchmark` keeps the single factor, the one form
  under which member rows add up to the ACO figure. The unit test pins the
  two methods agreeing within the bound, parting where the types straddle
  it, and parting where every type is above it; the model docs and README
  describe both and why the member fact carries one.

### Changed

- The image build moved from `scripts/build_release_image.sh` into
  `scripts/build_image.sh`, which the push script and the release workflow
  both call. Builds now go through `docker buildx build` with `SOURCE_DATE_EPOCH`
  set to the commit time, layer timestamps rewritten to it, and provenance and
  SBOM attestations off. Needs BuildKit 0.13 or newer.
- `cms_alr_connector` is pinned to a commit in `packages.yml` (`24302c5`,
  the merge of tuva-health/cms_alr_connector#4) instead of tracking its
  default branch; that was the last git dependency pinned only in the lock,
  so regenerating the lock can no longer pull an unreviewed ALR commit
  (P-TUVA-14). Over the release the lock moved from the previous revision to
  `51e1483`, which keeps CMS-HCC risk scores at ten decimals instead of
  rounding them to two (the member risk ratios and the risk-adjusted
  benchmark rates inherit the recovered precision on the next build), and
  then to `24302c5`. The ALR change between those two commits touches only
  its own `packages.yml`, `package-lock.yml`, and `.gitignore`; the resolved
  packages are unchanged (`medicare_cclf_connector` `603a258`,
  `the_tuva_project` from GitHub at `v0.17.2`, `cc3b8ce`).

### Fixed

- `dbt deps` works again. The dbt Hub entry for `the_tuva_project` 1.0.0
  publishes `require_dbt_version` as the single string `">=1.10.5,<3.0.0"`,
  which dbt-core's semver parser rejects, and dbt reads every Hub version of a
  package even when `package-lock.yml` pins one. The lock now installs
  `the_tuva_project` from GitHub at the `v0.17.2` tag commit (`cc3b8ce`), the
  same code the Hub's 0.17.2 served, so `dbt deps` never queries the Hub for
  it. This matches how `medicare_cclf_connector` now installs it.

## [0.2.0] - 2026-09-04

First formal release of the converged baseline. Validated end to end in a
client dev and prod deployment on 2026-09-03/04.

### Added

- Pinned runtime and dependency baseline. `dbt-core`, `dbt-duckdb`, `duckdb`,
  and `dbt-snowflake` are pinned exactly, with `sqlparse` and `urllib3`
  security floors; `uv.lock` and `package-lock.yml` are tracked so a clean
  checkout builds the same environment. A dependency contract test guards the
  pins.
- Generic profile scaffold and env-var contract. The dbt profile is named
  `cms_mssp_connector` and is resolved from a git-ignored `config/profiles.yml`
  overlay; `config/profiles.example.yml` documents the profile structure, with
  every warehouse identity supplied as an `env_var()` reference so no account,
  user, role, warehouse, database, or schema literal enters the tree.
- Parameterized phase-grammar entrypoint (`scripts/run_dbt.sh`): a
  seed, snapshot, run build phase and an isolated test phase, fail-fast per
  command, with the target-to-database mapping and input schema read from
  `MSSP_DEV_DATABASE`, `MSSP_PROD_DATABASE`, and `MSSP_INPUT_SCHEMA` and a
  missing value failing closed. A runtime contract test covers the grammar.
- Output-set and placement verifier (`scripts/verify_manifest.py`). It checks
  the dbt version and locked package revisions against `requirements.txt` and
  `package-lock.yml`, the 22 enabled MSSP outputs, the 5 AALR/CCLF boundary
  outputs, the 20 benchmark staging views (BNMRK, AEXPU, QEXPU) and the 2
  final benchmark facts, their schema and alias placement, and a transitive
  enabled path into Tuva. The placement database is supplied with
  `--database` or derived from the manifest when omitted, so the tree carries
  no placement identity, and no full-graph hash is checked (TUVA-26).
- Hardened two-stage runtime image: a uv build on a digest-pinned
  `python:3.10.21-slim-bookworm` with snapshot-pinned apt packages; the
  runtime stage removes pip, runs as a non-root user, keeps `/app` read-only
  with a writable log path, and gates the build on `dbt parse`, the manifest
  verifier, and a non-root smoke parse.
- Release provenance scripts: `scripts/create_release_metadata.py` bakes the
  source commit, release id, and dependency and manifest digests into the
  image and binds them to the pushed image digest, and
  `scripts/build_release_image.sh` refuses a dirty or non-canonical source
  before building. Neither runs a full-graph manifest hash or a separate
  repository verification step. A release contract test covers both.

### Changed

- The release builder takes a configurable `RELEASE_REF` (default
  `origin/main`) so a local-only release needs no ref rewriting, and now
  pushes the image, requires an immutable ECR repository, captures the pushed
  `repository@sha256` digest, and binds it to the baked metadata in
  `release-metadata/<release-id>.json`; the interpreter is checked before
  anything is pushed, and `release-metadata/` is git-ignored (TUVA-54).
- README setup instructions refer to the `cms_mssp_connector` profile name.

[Unreleased]: https://github.com/tuva-health/cms_mssp_connector/compare/v1.2.0...HEAD
[1.2.0]: https://github.com/tuva-health/cms_mssp_connector/compare/v1.1.1...v1.2.0
[1.1.1]: https://github.com/tuva-health/cms_mssp_connector/compare/v1.1.0...v1.1.1
[1.1.0]: https://github.com/tuva-health/cms_mssp_connector/compare/v1.0.1...v1.1.0
[1.0.1]: https://github.com/tuva-health/cms_mssp_connector/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/tuva-health/cms_mssp_connector/compare/v0.3.0...v1.0.0
[0.3.0]: https://github.com/tuva-health/cms_mssp_connector/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/tuva-health/cms_mssp_connector/releases/tag/v0.2.0
