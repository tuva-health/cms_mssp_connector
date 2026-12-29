{#-
    AEXPU Table 1, typed. One workbook per benchmark year, so a delivery
    contributes three rows' worth of BENCHMARK_YEAR here where the BNMRK models
    contribute one submission.

    BENCHMARK_YEAR_LABEL is derived by counting *back* from the most recent
    benchmark year in the delivery, so the newest workbook is always BY3. Rank
    forward from the oldest and a delivery that shipped only part of its window
    would silently relabel BY3 as BY1 — and [A] is read from BY3.

    ENROLLMENT_TYPE is populated only inside the two sections CMS names for
    enrollment type. Elsewhere — component expenditures, utilization rates — the
    row label names a service category, not a cohort, and the column is NULL by
    design rather than unmapped.

    The final settlement bundle carries an AEXPU too, for the performance year.
    It is not a benchmark-year workbook, so it stays out. Its submission
    ('STLMT.' plus the stamp, workbook contract 1.1.0 and later) holds that one
    workbook, which would otherwise rank first for its own year and count
    itself BY3 beside the benchmark delivery's BY3 (TUVA-159).
-#}

with source as (

    select * from {{ ref('stg_aexpu_table_1') }}
    where coalesce(SUBMISSION_ID, '') not like 'STLMT.%'

),

enrollment_type as (

    select * from {{ ref('mssp_enrollment_type') }}

),

ranked as (

    select
        source.*,

        {{ benchmark_submission_rank(['ACO_ID', 'PERFORMANCE_YEAR', 'BENCHMARK_YEAR']) }} as SUBMISSION_RANK,

        dense_rank() over (
            partition by source.ACO_ID, source.PERFORMANCE_YEAR, source.SUBMISSION_ID
            order by source.BENCHMARK_YEAR desc
        ) as BENCHMARK_YEAR_RANK_DESC

    from source

)

select
    ranked.ACO_ID                                       as ACO_ID,
    ranked.PERFORMANCE_YEAR                             as PERFORMANCE_YEAR,
    ranked.BENCHMARK_YEAR                               as BENCHMARK_YEAR,

    case
        when ranked.BENCHMARK_YEAR is not null
        then {{ dbt.concat([
                "'BY'",
                "cast(4 - ranked.BENCHMARK_YEAR_RANK_DESC as " ~ dbt.type_string() ~ ")"
             ]) }}
    end                                                 as BENCHMARK_YEAR_LABEL,

    ranked.SUBMISSION_ID                                as SUBMISSION_ID,
    ranked.FILE_DATE                                    as FILE_DATE,
    ranked.SUBMISSION_RANK                              as SUBMISSION_RANK,
    ranked.SUBMISSION_RANK = 1                          as IS_LATEST_SUBMISSION,
    ranked.SECTION_LABEL                                as SECTION_LABEL,

    {{ expenditure_table_1_metric('ranked.SECTION_LABEL', 'ranked.ROW_LABEL') | indent(4) }}
                                                        as METRIC,

    ranked.ROW_LABEL                                    as ROW_LABEL,

{{ benchmark_enrollment_type_columns('ranked', 'enrollment_type', only_enrollment_type_sections=true) }},

    ranked.COLUMN_LABEL                                 as COLUMN_LABEL,

    {{ expenditure_table_1_column_variant('ranked.COLUMN_LABEL') | indent(4) }}
                                                        as COLUMN_VARIANT,

    ranked.VALUE_TEXT                                   as VALUE_TEXT,
    ranked.VALUE_NUMERIC                                as VALUE_NUMERIC,
    ranked.FILE_PATH                                    as FILE_PATH,
    ranked.DIRECTORY_NAME                               as DIRECTORY_NAME,
    ranked.FILE_NAME                                    as FILE_NAME,
    ranked.ROW_NUM                                      as ROW_NUM

from ranked

left join enrollment_type
    on upper(trim(ranked.ROW_LABEL)) = enrollment_type.ROW_LABEL_UPPER
