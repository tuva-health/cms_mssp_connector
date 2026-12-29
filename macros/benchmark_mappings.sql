{#-
    Shared workbook-typing expressions for the intermediate benchmark models:
    submission ranking, enrollment-type column mapping, and the AEXPU/QEXPU
    Table 1 section and comparison-column vocabularies.
-#}

{#- Total ordering of workbook deliveries within a window: newest dated
    delivery first, then submission stamp, with FILE_PATH breaking any tie
    so IS_LATEST_SUBMISSION cannot fan out. -#}
{%- macro benchmark_submission_rank(partition_columns, relation_alias='source') -%}
dense_rank() over (
    partition by {% for col in partition_columns %}{{ relation_alias }}.{{ col }}{{ ', ' if not loop.last }}{% endfor %}
    order by {{ relation_alias }}.FILE_DATE desc nulls last, {{ relation_alias }}.SUBMISSION_ID desc, {{ relation_alias }}.FILE_PATH desc
)
{%- endmacro -%}

{#- Canonical enrollment type, display label and sort key resolved from
    mssp_enrollment_type.

    Two modes:
      * only_enrollment_type_sections=false (BNMRK tables and QEXPU Table 2):
        rows whose ROW_LABEL repeats SECTION_LABEL map to 'total'; any other
        unrecognised label maps to 'unmapped'.
      * only_enrollment_type_sections=true (AEXPU/QEXPU Table 1): populated
        only inside sections whose heading mentions 'ENROLLMENT TYPE'; NULL
        outside those sections so service-category rows are not flagged
        unmapped. -#}
{%- macro benchmark_enrollment_type_columns(relation_alias='ranked', seed_alias='enrollment_type', only_enrollment_type_sections=false) -%}
{%- if only_enrollment_type_sections -%}
    case
        when upper(trim({{ relation_alias }}.SECTION_LABEL)) like '%ENROLLMENT TYPE%'
        then coalesce({{ seed_alias }}.ENROLLMENT_TYPE, 'unmapped')
    end                                                 as ENROLLMENT_TYPE,

    case
        when upper(trim({{ relation_alias }}.SECTION_LABEL)) like '%ENROLLMENT TYPE%'
        then coalesce({{ seed_alias }}.ENROLLMENT_TYPE_LABEL, 'Unmapped')
    end                                                 as ENROLLMENT_TYPE_LABEL,

    case
        when upper(trim({{ relation_alias }}.SECTION_LABEL)) like '%ENROLLMENT TYPE%'
        then coalesce({{ seed_alias }}.ENROLLMENT_TYPE_SORT, 99)
    end                                                 as ENROLLMENT_TYPE_SORT
{%- else -%}
    coalesce(
        {{ seed_alias }}.ENROLLMENT_TYPE,
        case when {{ relation_alias }}.ROW_LABEL = {{ relation_alias }}.SECTION_LABEL then 'total' end,
        'unmapped'
    )                                                   as ENROLLMENT_TYPE,

    coalesce(
        {{ seed_alias }}.ENROLLMENT_TYPE_LABEL,
        case when {{ relation_alias }}.ROW_LABEL = {{ relation_alias }}.SECTION_LABEL then 'Total' end,
        'Unmapped'
    )                                                   as ENROLLMENT_TYPE_LABEL,

    coalesce(
        {{ seed_alias }}.ENROLLMENT_TYPE_SORT,
        case when {{ relation_alias }}.ROW_LABEL = {{ relation_alias }}.SECTION_LABEL then 9 end,
        99
    )                                                   as ENROLLMENT_TYPE_SORT
{%- endif -%}
{%- endmacro -%}

{#- Canonical metric name for an AEXPU or QEXPU Table 1 section heading. -#}
{%- macro expenditure_table_1_metric(section_col, row_col) -%}
case
    when nullif(trim({{ section_col }}), '') is null
         and upper(trim({{ row_col }})) = 'TOTAL ASSIGNED BENEFICIARIES'
        then 'total_assigned_beneficiaries'
    when nullif(trim({{ section_col }}), '') is null
         and upper(trim({{ row_col }})) = 'NUMBER OF ACOS'
        then 'number_of_acos'
    when upper(trim({{ section_col }}))
            = 'TOTAL EXPENDITURES BY ASSIGNED BENEFICIARY MEDICARE ENROLLMENT TYPE'
        then 'total_expenditures_per_capita'
    when upper(trim({{ section_col }}))
            = 'PERSON YEARS BY ASSIGNED BENEFICIARY MEDICARE ENROLLMENT TYPE'
        then 'person_years'
    when upper(trim({{ section_col }}))
            = 'COMPONENT EXPENDITURES PER ASSIGNED BENEFICIARY'
        then 'component_expenditures_per_beneficiary'
    when upper(trim({{ section_col }}))
            = 'ADDITIONAL UTILIZATION RATES (PER 1,000 PERSON YEARS)'
        then 'additional_utilization_rates'
    when upper(trim({{ section_col }}))
            = 'ASSIGNED BENEFICIARIES WITH NON-CLAIMS BASED PAYMENTS'
        then 'non_claims_based_payments'
    when upper(trim({{ section_col }}))
            = 'ASSIGNED BENEFICIARIES WHO DECLINED DATA SHARING'
        then 'declined_data_sharing'
    else 'unmapped'
end
{%- endmacro -%}

{#- Canonical comparison-column variant for AEXPU and QEXPU Table 1. The
    prefix match folds 'National Assignable FFS' and 'National Assignable FFS
    12-Month'. -#}
{%- macro expenditure_table_1_column_variant(column_col) -%}
case
    when upper(trim({{ column_col }})) = 'ACO-SPECIFIC'
        then 'aco_specific'
    when upper(trim({{ column_col }})) = 'ALL MSSP ACOS'
        then 'all_mssp_acos'
    when upper(trim({{ column_col }})) like 'NATIONAL ASSIGNABLE FFS%'
        then 'national_assignable_ffs'
    else 'unmapped'
end
{%- endmacro -%}
