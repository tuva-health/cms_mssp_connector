{#-
    QEXPU Table 1, typed — the quarterly counterpart of int_expenditures_annual,
    and the source of [B], [N], [Q] and [S].

    PERIOD carries the quarter CMS reported ('<YYYY>Q<N>'); QUARTER_NUM splits
    the quarter out of it so the report period can be ordered. Unlike QEXPU
    Table 2, this sheet reports one period per workbook — the quarter here is a
    property of the delivery, not of a column.
-#}

with source as (

    select * from {{ ref('stg_qexpu_table_1') }}

),

enrollment_type as (

    select * from {{ ref('mssp_enrollment_type') }}

),

ranked as (

    select
        source.*,
        {{ benchmark_submission_rank(['ACO_ID', 'PERFORMANCE_YEAR', 'PERIOD']) }} as SUBMISSION_RANK
    from source

)

select
    ranked.ACO_ID                                       as ACO_ID,
    ranked.PERFORMANCE_YEAR                             as PERFORMANCE_YEAR,
    ranked.PERIOD                                       as PERIOD,

    {#- '____Q_' is a shape check, not a regex: SIMILAR TO is unavailable on
        Snowflake, and the literal digit list is what actually makes the cast
        safe on every adapter. -#}
    case
        when upper(trim(ranked.PERIOD)) like '____Q_'
             and substring(trim(ranked.PERIOD), 6, 1) in ('1', '2', '3', '4')
        then cast(substring(trim(ranked.PERIOD), 6, 1) as {{ dbt.type_int() }})
    end                                                 as QUARTER_NUM,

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
