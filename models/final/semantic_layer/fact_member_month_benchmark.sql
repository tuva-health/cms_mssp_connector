{#-
    The benchmark applied to every member-month of the Tuva semantic layer,
    on the key fact_member_months already carries, MEMBER_MONTH_ID, so a
    report model joins the two one to one and reads a benchmark beside each
    member's spend. MEMBER_MONTH_SK is carried too, for joins written before
    semantic-layer 1.0, which deprecated it: it is person_id|year_month and is
    no longer unique once Core carries more than one payer or plan for a
    person-month.

    Three rates per member per month, each one step more specific than the
    last: [P]/12, the ACO mean projected updated benchmark, the same number
    on every row of a performance year; [M]/12 for the member's enrollment
    type; and that type rate scaled by the member's CMS prospective HCC score
    over the BY3 CMS-HCC score [C] for the type. The last is uncapped, and a
    fourth column caps it: CMS limits how far the ACO's aggregate risk ratio
    may move between BY3 and the performance year, and fact_benchmark_aco_quarter
    computes that cap once per year as a single factor. It is read here off
    the IS_CURRENT_PROJECTION row of the same ACO and year and multiplied
    into every member's rate, so relative risk between members is kept and
    the capped rates sum to the capped ACO benchmark applied to the member
    mix. The contract in _models.yml says so on the columns.

    One projection serves a performance year. The two _current models have
    already reduced the benchmark facts to the latest calculable delivery, so
    all that is chosen here is the quarter: the highest QUARTER_NUM for the
    year, by default the most recent one CMS has reported. The choice is made
    once, on fct_projected_savings_current, and the enrollment-type rates and
    the BY3 scores are then read at exactly that ACO, year, period and
    benchmark submission, so a row's three rates cannot come from three
    deliveries. Their stamps are carried so a reader can see which.

    The spine has no ACO on it, and the connector is deployed one ACO at a
    time, so the projection joins on performance year alone and ACO_ID is
    taken from it. If the benchmark inputs ever carry two ACOs for one year
    the rank below keeps one (lowest ACO_ID) rather than doubling the fact,
    and assert_one_aco_projection_per_performance_year warns. The BY3 scores
    are ranked the same way within a submission: a redelivered workbook under
    the same stamp keeps the grain whole instead of doubling a row.

    Enrollment type and the score arrive from int_member_month_risk and are
    used as they are. A member-month without a score gets a NULL ratio and a
    NULL risk-adjusted rate — RISK_SCORE_SOURCE is NULL on exactly those rows
    — and keeps the flat and type rates; one without a resolved type keeps the
    flat rate only. A member-month in a year that has no calculable projection
    keeps its row with every rate NULL and HAS_BENCHMARK false, because the
    join to fact_member_months has to hold across the whole spine or the
    semantic layer would silently drop members from a report.

    The variances compare the member's medical paid amount, not total paid,
    with the rates. The benchmark is built from per capita Parts A and B
    fee-for-service expenditures (42 CFR 425.652(a)), so the Part D pharmacy
    spend in total paid has no counterpart in any rate. TOTAL_PAID is still
    carried for reports that want the member's whole spend.

    The divisions and products go through to_double and safe_divide like the
    rest of the project; see those macros. The ratio divides by [C] as printed:
    the assignment-list scores are already on the national mean of 1.0 basis
    that [C] is renormalised to, which int_member_month_risk documents.

    Settled years (TUVA-162) carry CMS's settlement view beside the
    projection, never in place of it: the month's type and score from the
    settlement AALR (int_settlement_member_month_risk), that score over the
    settlement workbook's BY3 [B] for the type, and the type's final A1 [I]
    as computed from the settlement population (int_settlement_risk_ratio).
    They are NULL on a month the settlement population does not cover. The
    join is on person and month alone, like the projection's: should two
    settlement MBIs resolve to one person-month, the directly matched MBI,
    then the lowest ACO and MBI, is kept, so the grain holds.

    IS_SETTLED (TUVA-160) is fct_settlement having a row for the row's ACO
    and year; ACO_ID is the projection's, so a year with no projection is not
    shown as settled. Beside the flat and type rates sit the settled ones,
    Table 2 [I] / 12 and the [G] of the month's settlement type / 12.
-#}

with member_months as (

    select
        member_month_id                                     as MEMBER_MONTH_ID,
        member_month_sk                                     as MEMBER_MONTH_SK,
        person_id                                           as PERSON_ID,
        data_source                                         as DATA_SOURCE,
        patient_source_key                                  as PATIENT_SOURCE_KEY,
        year_month                                          as YEAR_MONTH,
        {{ cast_year_or_null('year_nbr') }}                 as PERFORMANCE_YEAR,
        total_paid                                          as TOTAL_PAID,
        medical_paid                                        as MEDICAL_PAID
    from {{ ref('semantic_layer', 'semantic_layer__fact_member_months') }}

),

member_risk as (

    select
        PERSON_ID,
        DATA_SOURCE,
        YEAR_MONTH,
        IS_ASSIGNED,
        ENROLLMENT_TYPE,
        ENROLLMENT_TYPE_SOURCE,
        RISK_SCORE,
        RISK_SCORE_SOURCE
    from {{ ref('int_member_month_risk') }}

),

-- One projection per performance year: the latest reported quarter on the
-- latest calculable delivery. Rows arrive already filtered to that delivery.
projection as (

    select *
    from (
        select
            ACO_ID,
            PERFORMANCE_YEAR,
            PERIOD,
            QUARTER_NUM,
            BENCHMARK_SUBMISSION_ID,
            QUARTERLY_SUBMISSION_ID,
            IS_AGREEMENT_DEFAULTED,
            MEAN_PROJECTED_UPDATED_BENCHMARK_PMPM,
            row_number() over (
                partition by PERFORMANCE_YEAR
                order by QUARTER_NUM desc, ACO_ID
            )                                               as PROJECTION_RANK
        from {{ ref('fct_projected_savings_current') }}
    ) as ranked
    where PROJECTION_RANK = 1

),

-- Pre-join the tiny year-level dimensions (projection, cap factor, settlement)
-- once per performance year rather than joining each separately onto the full
-- member-month spine.
year_benchmark as (

    select
        projection.ACO_ID,
        projection.PERFORMANCE_YEAR,
        projection.PERIOD,
        projection.QUARTER_NUM,
        projection.BENCHMARK_SUBMISSION_ID,
        projection.QUARTERLY_SUBMISSION_ID,
        projection.IS_AGREEMENT_DEFAULTED,
        {{ to_double('projection.MEAN_PROJECTED_UPDATED_BENCHMARK_PMPM') }}
                                                            as FLAT_BENCHMARK_PMPM,
        cap_factors.CAP_FACTOR                              as CAP_FACTOR,
        settled_year.ACO_ID is not null                     as IS_SETTLED,
        settled_year.SUBMISSION_ID                          as SETTLEMENT_SUBMISSION_ID,
        {{ to_double('settled_year.UPDATED_BENCHMARK') }} / {{ to_double(12) }}
                                                            as SETTLEMENT_FLAT_BENCHMARK_PMPM
        {%- for enrollment_type in settlement_enrollment_types() %},
        settled_year.UPDATED_BENCHMARK_{{ enrollment_type | upper }}
                                                            as SETTLED_UPDATED_BENCHMARK_{{ enrollment_type | upper }}
        {%- endfor %}
    from projection
    left join (
        select
            ACO_ID,
            PERFORMANCE_YEAR,
            CAP_FACTOR
        from {{ ref('fact_benchmark_aco_quarter') }}
        where IS_CURRENT_PROJECTION
    ) as cap_factors
        on cap_factors.ACO_ID = projection.ACO_ID
        and cap_factors.PERFORMANCE_YEAR = projection.PERFORMANCE_YEAR
    left join {{ ref('fct_settlement') }} as settled_year
        on settled_year.ACO_ID = projection.ACO_ID
        and settled_year.PERFORMANCE_YEAR = projection.PERFORMANCE_YEAR

),

-- [M]/12 by enrollment type, at exactly the projection's pairing.
enrollment_type_rates as (

    select
        rates.ACO_ID,
        rates.PERFORMANCE_YEAR,
        rates.ENROLLMENT_TYPE,
        rates.PROJECTED_UPDATED_BENCHMARK_EXPENDITURE_PMPM
    from {{ ref('fct_projected_benchmark_by_enrollment_type_current') }} as rates
    inner join projection
        on projection.ACO_ID = rates.ACO_ID
        and projection.PERFORMANCE_YEAR = rates.PERFORMANCE_YEAR
        and projection.PERIOD = rates.PERIOD
        and projection.BENCHMARK_SUBMISSION_ID = rates.BENCHMARK_SUBMISSION_ID

),

-- [C] at BY3 by enrollment type, from the projection's benchmark delivery.
by3_scores as (

    select
        ACO_ID,
        PERFORMANCE_YEAR,
        ENROLLMENT_TYPE,
        ACO_RISK_SCORE
    from (
        select
            scores.ACO_ID,
            scores.PERFORMANCE_YEAR,
            scores.ENROLLMENT_TYPE,
            scores.ACO_RISK_SCORE,
            row_number() over (
                partition by scores.ACO_ID, scores.PERFORMANCE_YEAR, scores.ENROLLMENT_TYPE
                order by scores.FILE_DATE desc nulls last, scores.FILE_PATH desc
            )                                               as SCORE_RANK
        from {{ ref('int_benchmark_risk_scores') }} as scores
        inner join projection
            on projection.ACO_ID = scores.ACO_ID
            and projection.PERFORMANCE_YEAR = scores.PERFORMANCE_YEAR
            and projection.BENCHMARK_SUBMISSION_ID = scores.SUBMISSION_ID
        where scores.BY_LABEL = 'BY3'
    ) as ranked
    where SCORE_RANK = 1

),

-- Combine the two small per-type lookup tables into a single broadcast join.
type_benchmark as (

    select
        coalesce(enrollment_type_rates.ACO_ID, by3_scores.ACO_ID)
                                                            as ACO_ID,
        coalesce(enrollment_type_rates.PERFORMANCE_YEAR, by3_scores.PERFORMANCE_YEAR)
                                                            as PERFORMANCE_YEAR,
        coalesce(enrollment_type_rates.ENROLLMENT_TYPE, by3_scores.ENROLLMENT_TYPE)
                                                            as ENROLLMENT_TYPE,
        {{ to_double('enrollment_type_rates.PROJECTED_UPDATED_BENCHMARK_EXPENDITURE_PMPM') }}
                                                            as ENROLLMENT_TYPE_BENCHMARK_PMPM,
        by3_scores.ACO_RISK_SCORE                           as BY3_ENROLLMENT_TYPE_RISK_SCORE
    from enrollment_type_rates
    full outer join by3_scores
        on by3_scores.ACO_ID = enrollment_type_rates.ACO_ID
        and by3_scores.PERFORMANCE_YEAR = enrollment_type_rates.PERFORMANCE_YEAR
        and by3_scores.ENROLLMENT_TYPE = enrollment_type_rates.ENROLLMENT_TYPE

),

-- One settlement row per person-month (TUVA-162). Rank and filter to rank 1
-- before joining int_settlement_risk_ratio so duplicate MBI rows are discarded
-- before the join and safe_divide.
settlement_deduped as (

    select
        ACO_ID,
        PERFORMANCE_YEAR,
        PERSON_ID,
        YEAR_MONTH,
        ENROLLMENT_TYPE,
        RISK_SCORE
    from (
        select
            ACO_ID,
            PERFORMANCE_YEAR,
            PERSON_ID,
            YEAR_MONTH,
            ENROLLMENT_TYPE,
            RISK_SCORE,
            row_number() over (
                partition by PERSON_ID, YEAR_MONTH
                order by
                    case when MBI_CROSSWALK_SOURCE = 'direct' then 0 else 1 end,
                    ACO_ID,
                    BENE_MBI_ID
            )                                               as SETTLEMENT_RANK
        from {{ ref('int_settlement_member_month_risk') }}
        where PERSON_ID is not null
    ) as ranked
    where SETTLEMENT_RANK = 1

),

settlement as (

    select
        settlement_deduped.PERSON_ID,
        settlement_deduped.YEAR_MONTH,
        settlement_deduped.ENROLLMENT_TYPE                  as SETTLEMENT_ENROLLMENT_TYPE,
        settlement_deduped.RISK_SCORE                       as SETTLEMENT_RISK_SCORE,
        {{ safe_divide('settlement_deduped.RISK_SCORE', 'settlement_ratio.BY3_CMS_HCC_RISK_SCORE') }}
                                                            as SETTLEMENT_RISK_RATIO,
        settlement_ratio.FINAL_RISK_RATIO                   as SETTLEMENT_FINAL_RISK_RATIO
    from settlement_deduped
    left join {{ ref('int_settlement_risk_ratio') }} as settlement_ratio
        on settlement_ratio.ACO_ID = settlement_deduped.ACO_ID
        and settlement_ratio.PERFORMANCE_YEAR = settlement_deduped.PERFORMANCE_YEAR
        and settlement_ratio.ENROLLMENT_TYPE = settlement_deduped.ENROLLMENT_TYPE

),

rates as (

    select
        member_months.MEMBER_MONTH_ID                       as MEMBER_MONTH_ID,
        member_months.MEMBER_MONTH_SK                       as MEMBER_MONTH_SK,
        member_months.PERSON_ID                             as PERSON_ID,
        member_months.DATA_SOURCE                           as DATA_SOURCE,
        member_months.PATIENT_SOURCE_KEY                    as PATIENT_SOURCE_KEY,
        member_months.YEAR_MONTH                            as YEAR_MONTH,
        member_months.PERFORMANCE_YEAR                      as PERFORMANCE_YEAR,
        year_benchmark.ACO_ID                               as ACO_ID,
        coalesce(member_risk.IS_ASSIGNED, false)            as IS_ASSIGNED,
        member_risk.ENROLLMENT_TYPE                         as ENROLLMENT_TYPE,
        member_risk.ENROLLMENT_TYPE_SOURCE                  as ENROLLMENT_TYPE_SOURCE,
        member_risk.RISK_SCORE                              as RISK_SCORE,
        member_risk.RISK_SCORE_SOURCE                       as RISK_SCORE_SOURCE,
        type_benchmark.BY3_ENROLLMENT_TYPE_RISK_SCORE       as BY3_ENROLLMENT_TYPE_RISK_SCORE,

        {{ safe_divide('member_risk.RISK_SCORE', 'type_benchmark.BY3_ENROLLMENT_TYPE_RISK_SCORE') }}
                                                            as RISK_RATIO,

        year_benchmark.FLAT_BENCHMARK_PMPM                  as FLAT_BENCHMARK_PMPM,
        type_benchmark.ENROLLMENT_TYPE_BENCHMARK_PMPM       as ENROLLMENT_TYPE_BENCHMARK_PMPM,
        year_benchmark.CAP_FACTOR                           as CAP_FACTOR,

        member_months.TOTAL_PAID                            as TOTAL_PAID,
        member_months.MEDICAL_PAID                          as MEDICAL_PAID,
        year_benchmark.PERFORMANCE_YEAR is not null         as HAS_BENCHMARK,
        year_benchmark.PERIOD                               as BENCHMARK_PERIOD,
        year_benchmark.QUARTER_NUM                          as BENCHMARK_QUARTER_NUM,
        year_benchmark.BENCHMARK_SUBMISSION_ID              as BENCHMARK_SUBMISSION_ID,
        year_benchmark.QUARTERLY_SUBMISSION_ID              as QUARTERLY_SUBMISSION_ID,
        year_benchmark.IS_AGREEMENT_DEFAULTED               as IS_AGREEMENT_DEFAULTED,

        {#- the settlement view beside the projection (TUVA-162) -#}
        settlement.SETTLEMENT_ENROLLMENT_TYPE               as SETTLEMENT_ENROLLMENT_TYPE,
        settlement.SETTLEMENT_RISK_SCORE                    as SETTLEMENT_RISK_SCORE,
        settlement.SETTLEMENT_RISK_RATIO                    as SETTLEMENT_RISK_RATIO,
        settlement.SETTLEMENT_FINAL_RISK_RATIO              as SETTLEMENT_FINAL_RISK_RATIO,

        {#- CMS's settled benchmark beside the projection's rates (TUVA-160) -#}
        coalesce(year_benchmark.IS_SETTLED, false)          as IS_SETTLED,
        year_benchmark.SETTLEMENT_SUBMISSION_ID             as SETTLEMENT_SUBMISSION_ID,
        year_benchmark.SETTLEMENT_FLAT_BENCHMARK_PMPM       as SETTLEMENT_FLAT_BENCHMARK_PMPM,
        {{ to_double(settlement_field_at_type('year_benchmark', 'SETTLED_UPDATED_BENCHMARK', 'settlement.SETTLEMENT_ENROLLMENT_TYPE')) }}
            / {{ to_double(12) }}                           as SETTLEMENT_ENROLLMENT_TYPE_BENCHMARK_PMPM

    from member_months

    left join member_risk
        on member_risk.PERSON_ID = member_months.PERSON_ID
        and member_risk.DATA_SOURCE = member_months.DATA_SOURCE
        and member_risk.YEAR_MONTH = member_months.YEAR_MONTH

    left join year_benchmark
        on year_benchmark.PERFORMANCE_YEAR = member_months.PERFORMANCE_YEAR

    left join type_benchmark
        on type_benchmark.ACO_ID = year_benchmark.ACO_ID
        and type_benchmark.PERFORMANCE_YEAR = year_benchmark.PERFORMANCE_YEAR
        and type_benchmark.ENROLLMENT_TYPE = member_risk.ENROLLMENT_TYPE

    left join settlement
        on settlement.PERSON_ID = member_months.PERSON_ID
        and settlement.YEAR_MONTH = member_months.YEAR_MONTH

),

benchmarked as (

    select
        rates.*,
        {#- type rate x (score / BY3 [C]), uncapped -#}
        ENROLLMENT_TYPE_BENCHMARK_PMPM * RISK_RATIO         as RISK_ADJUSTED_BENCHMARK_PMPM,
        {#- the uncapped rate x the year's cap factor -#}
        (ENROLLMENT_TYPE_BENCHMARK_PMPM * RISK_RATIO) * CAP_FACTOR
                                                            as RISK_ADJUSTED_BENCHMARK_PMPM_CAPPED
    from rates

)

select
    MEMBER_MONTH_ID,
    MEMBER_MONTH_SK,
    PERSON_ID,
    DATA_SOURCE,
    PATIENT_SOURCE_KEY,
    YEAR_MONTH,
    PERFORMANCE_YEAR,
    ACO_ID,
    IS_ASSIGNED,
    ENROLLMENT_TYPE,
    ENROLLMENT_TYPE_SOURCE,
    RISK_SCORE,
    RISK_SCORE_SOURCE,
    BY3_ENROLLMENT_TYPE_RISK_SCORE,
    RISK_RATIO,
    FLAT_BENCHMARK_PMPM,
    ENROLLMENT_TYPE_BENCHMARK_PMPM,
    RISK_ADJUSTED_BENCHMARK_PMPM,
    CAP_FACTOR,
    RISK_ADJUSTED_BENCHMARK_PMPM_CAPPED,
    TOTAL_PAID,
    MEDICAL_PAID,

    {#- actual minus benchmark, both Parts A and B -#}
    {{ to_double('MEDICAL_PAID') }} - FLAT_BENCHMARK_PMPM   as VARIANCE_TO_FLAT,
    {{ to_double('MEDICAL_PAID') }} - ENROLLMENT_TYPE_BENCHMARK_PMPM
                                                            as VARIANCE_TO_ENROLLMENT_TYPE,
    {{ to_double('MEDICAL_PAID') }} - RISK_ADJUSTED_BENCHMARK_PMPM
                                                            as VARIANCE_TO_RISK_ADJUSTED,
    {{ to_double('MEDICAL_PAID') }} - RISK_ADJUSTED_BENCHMARK_PMPM_CAPPED
                                                            as VARIANCE_TO_RISK_ADJUSTED_CAPPED,

    HAS_BENCHMARK,
    BENCHMARK_PERIOD,
    BENCHMARK_QUARTER_NUM,
    BENCHMARK_SUBMISSION_ID,
    QUARTERLY_SUBMISSION_ID,
    IS_AGREEMENT_DEFAULTED,
    SETTLEMENT_ENROLLMENT_TYPE,
    SETTLEMENT_RISK_SCORE,
    SETTLEMENT_RISK_RATIO,
    SETTLEMENT_FINAL_RISK_RATIO,
    IS_SETTLED,
    SETTLEMENT_SUBMISSION_ID,
    SETTLEMENT_FLAT_BENCHMARK_PMPM,
    SETTLEMENT_ENROLLMENT_TYPE_BENCHMARK_PMPM

from benchmarked
