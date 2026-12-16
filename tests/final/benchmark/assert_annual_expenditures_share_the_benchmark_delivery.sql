{{ config(severity = 'warn') }}

{#-
    Warns when a benchmark delivery has no AEXPU benchmark-year-3 workbook at or
    before it.

    CMS ships the three annual expenditure workbooks inside the preliminary and
    preliminary-final BNMRK bundles, so those files carry one delivery stamp and
    BENCHMARK_SUBMISSION_ID selects [A] from the AEXPU BY3 workbook, [J] from
    BNMRK Table 6 and [L] from BNMRK Table 1 out of one delivery. The final
    benchmark ships as the BNMRK workbook alone; fct_projected_benchmark_by_enrollment_type
    then reads [A] from the latest AEXPU delivered before it. What has to hold
    for [A] to exist at all is that some AEXPU BY3 workbook for the ACO and
    performance year was delivered at or before the benchmark, and that is what
    this asserts, against the intermediate models, where the two sets of stamps
    exist independently.

    Note what this test does NOT do. Comparing the fact's
    ANNUAL_EXPENDITURE_SUBMISSION_ID with its BENCHMARK_SUBMISSION_ID cannot
    catch a missing workbook: the model derives the first from the second.

    A warning, not an error, because the consequence is already visible: a
    benchmark delivery with no AEXPU at or before it finds no [A], and every row
    it produces is flagged IS_CALCULABLE = false. Nothing is silently wrong.
    What the warning adds is the reason, which the NULL does not carry.
-#}

with benchmark_delivery as (

    select distinct
        ACO_ID              as ACO_ID,
        PERFORMANCE_YEAR    as PERFORMANCE_YEAR,
        SUBMISSION_ID       as SUBMISSION_ID
    from {{ ref('int_benchmark_historical') }}

),

annual_delivery as (

    select distinct
        ACO_ID              as ACO_ID,
        PERFORMANCE_YEAR    as PERFORMANCE_YEAR,
        SUBMISSION_ID       as SUBMISSION_ID
    from {{ ref('int_expenditures_annual') }}
    where BENCHMARK_YEAR_LABEL = 'BY3'

)

select
    benchmark_delivery.ACO_ID,
    benchmark_delivery.PERFORMANCE_YEAR,
    benchmark_delivery.SUBMISSION_ID as BENCHMARK_SUBMISSION_ID
from benchmark_delivery
where not exists (
    select 1
    from annual_delivery
    where annual_delivery.ACO_ID = benchmark_delivery.ACO_ID
      and annual_delivery.PERFORMANCE_YEAR = benchmark_delivery.PERFORMANCE_YEAR
      and annual_delivery.SUBMISSION_ID <= benchmark_delivery.SUBMISSION_ID
)
