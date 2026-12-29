{#-
    Enrollment type and CMS prospective HCC risk score, one row per Tuva
    person, data source and month.

    The spine is core__member_month and nothing filters it: a month the
    assignment list does not cover keeps its row with IS_ASSIGNED false, so the
    benchmark can be applied to every member-month and the ones it cannot be
    applied to are visible rather than absent.

    The assignment list is keyed on MBI; Tuva is keyed on person_id, which the
    CCLF connector derives from the assignment-list MBI mapped through the CCLF
    beneficiary crosswalk. That mapping is reproduced here, in this order, so
    the two keys land in the same space: the MBI itself where it is already a
    Tuva person, the CCLF crosswalk's current MBI where it is not, and the MSSP
    excluded-beneficiary crosswalk after that. The order matters. The excluded-
    beneficiary crosswalk knows many MBIs that Tuva still carries as the person
    id, because Tuva was built through the CCLF crosswalk and not this one;
    consulting it first would move those members off their own person id.

    Assignment is pinned to one delivery per calendar year. CMS delivers the
    assignment list in performance-year packages, stamped D<YY> in the file
    name, and a package reaches into other years: the PY2026 package carries
    the PY2026 prospective-assignment window across 2025 (its initial AALR
    and its first quarterly lists) and re-delivers 2023 and 2024 as benchmark
    years, scored on the PY2026 model and normalisation basis. Letting those
    rows stand as 2025 or 2024 assignment mixes two performance years' scores
    and over-counts assigned member-months. So each assignment-list row is
    given the year its file reports — the Y<YYYY> token of a benchmark-year
    file, the <YYYY>Q<N> token of a quarterly file, otherwise the delivery
    stamp itself — and a member-month takes rows only from files reporting its
    own calendar year, and among those only from the earliest delivery that
    reports it. For the performance year itself that is its own delivery; for
    a benchmark year it is the delivery in which the year was first reported,
    so a later package never rewrites history. Rows from any other delivery
    are ignored for that month: a member known only to an off-year delivery
    is unassigned there, takes the type fallbacks and carries a NULL score.

    This is deliberately not cms_alr_connector's governing-file rule
    (TUVA-127, decision D1): ALR asks for the best data for a person-month,
    this model asks whether the person was assigned in the performance year
    containing it. The two disagree only while a benchmark-year file or the
    year's own Q4 list is missing. README, "Which member-months count as
    assigned", has the full explanation; the test_month_rule_* unit tests pin
    it.

    Two ranks keep the grain total against inputs that enforce nothing. Two
    assignment-list MBIs can resolve to one person in one month once a retired
    MBI is crosswalked, and the same month can appear in more than one
    delivery. Both are ranked and the first row taken, so a collision costs
    one row's provenance rather than a doubled member-month.

    Enrollment type resolves in priority order and is never defaulted; see the
    column documentation in _models.yml for each step. It is a monthly fact:
    the assignment list's monthly EnrollFlag for the month, as CMS types a
    person-month (TUVA-161/162), else its type score column, else the
    eligibility codes on the span covering the month. The type score column
    is not the month's type: on a quarterly or initial list it holds the most
    recent payment year's score, typed as the member was then. The score comes only
    from the assignment list, read from whichever layout the row carries: the
    populated per-type column on 2025+ files, or the monthly column for the
    row's own month on 2022-2024 files, where BENE_RSK_R_SCRE_NN holds the
    score for month NN of the performance year. The demographic-only DEM_*
    scores are never read: a new enrollee's score is the one CMS wrote in the
    column of their type. On a quarterly or initial list that score is the
    most recent available payment year's, which mid-PY is the BY3 year's
    (TUVA-161), so a ratio built from it is BY3-year based.
-#}

with member_months as (

    select distinct
        cast(person_id as {{ dbt.type_string() }})          as PERSON_ID,
        cast(data_source as {{ dbt.type_string() }})        as DATA_SOURCE,
        cast(year_month as {{ dbt.type_string() }})         as YEAR_MONTH
    from {{ ref('the_tuva_project', 'core__member_month') }}

),

persons as (

    select distinct PERSON_ID
    from member_months

),

-- Parse delivery and report years once per distinct file name rather than
-- per assignment-list row, and pin each reported year to the earliest
-- delivery package that reports it.
alr_files_parsed as (

    select
        FILE_NAME,

        -- D<YY> delivery stamp: the performance-year package the file came in.
        case
            when {{ dbt.position("'.D'", "FILE_NAME") }} > 0
            then {{ cast_year_or_null(dbt.concat(["'20'", "substring(FILE_NAME, " ~ dbt.position("'.D'", "FILE_NAME") ~ " + 2, 2)"])) }}
        end                                                     as DELIVERY_PERFORMANCE_YEAR,

        -- The year the file reports, where the name says so.
        case
            when {{ dbt.position("'.AALR.Y'", "FILE_NAME") }} > 0
            then {{ cast_year_or_null("substring(FILE_NAME, " ~ dbt.position("'.AALR.Y'", "FILE_NAME") ~ " + 7, 4)") }}
            when {{ dbt.position("'.QALR.'", "FILE_NAME") }} > 0
            then {{ cast_year_or_null("substring(FILE_NAME, " ~ dbt.position("'.QALR.'", "FILE_NAME") ~ " + 6, 4)") }}
        end                                                     as FILE_REPORT_YEAR
    from (
        select distinct cast(file_name as {{ dbt.type_string() }}) as FILE_NAME
        from {{ ref('cms_aalr_connector', 'enrollment') }}
        where current_bene_mbi_id is not null
          and file_name is not null
    ) as distinct_files

),

alr_files as (

    select
        FILE_NAME,
        DELIVERY_PERFORMANCE_YEAR,
        coalesce(FILE_REPORT_YEAR, DELIVERY_PERFORMANCE_YEAR)   as REPORT_YEAR
    from alr_files_parsed

),

pinned_delivery as (

    select
        REPORT_YEAR,
        min(DELIVERY_PERFORMANCE_YEAR)                          as DELIVERY_PERFORMANCE_YEAR
    from alr_files
    where REPORT_YEAR is not null
      and DELIVERY_PERFORMANCE_YEAR is not null
    group by REPORT_YEAR

),

alr_files_pinned as (

    select
        alr_files.FILE_NAME,
        alr_files.DELIVERY_PERFORMANCE_YEAR,
        alr_files.REPORT_YEAR,
        case
            when alr_files.REPORT_YEAR is not null
            then right({{ dbt.concat(["'0000'", "cast(alr_files.REPORT_YEAR as " ~ dbt.type_string() ~ ")"]) }}, 4)
        end                                                     as REPORT_YEAR_STR,
        pinned_delivery.REPORT_YEAR is not null                 as IS_PINNED_DELIVERY
    from alr_files
    left join pinned_delivery
        on pinned_delivery.REPORT_YEAR = alr_files.REPORT_YEAR
        and pinned_delivery.DELIVERY_PERFORMANCE_YEAR = alr_files.DELIVERY_PERFORMANCE_YEAR

),

-- Every assignment-list MBI, resolved to a Tuva person once.
mbi_keys as (

    select distinct
        cast(current_bene_mbi_id as {{ dbt.type_string() }})    as BENE_MBI_ID
    from {{ ref('cms_aalr_connector', 'enrollment') }}
    where current_bene_mbi_id is not null

),

{{ alr_mbi_to_person() }},

-- Every assignment-list row resolved to a person, flagged when it comes from
-- the pinned delivery of the month's own calendar year.
assignment_resolved as (

    select
        mbi_resolved.PERSON_ID,
        mbi_resolved.MBI_CROSSWALK_SOURCE,
        cast(enrollment.current_bene_mbi_id as {{ dbt.type_string() }})
                                                                as BENE_MBI_ID,
        cast(enrollment.bene_member_month as {{ dbt.type_string() }})
                                                                as YEAR_MONTH,
        enrollment.assignment_type                              as ASSIGNMENT_TYPE,
        enrollment.new_enrollee                                 as NEW_ENROLLEE,
        cast(enrollment.hcc_version as {{ dbt.type_string() }}) as HCC_VERSION,

        case
            when enrollment.esrd_score is not null then 'esrd'
            when enrollment.dis_score  is not null then 'disabled'
            when enrollment.agdu_score is not null then 'aged_dual'
            when enrollment.agnd_score is not null then 'aged_non_dual'
        end                                                     as SCORE_COLUMN_TYPE,

        coalesce(
            enrollment.esrd_score,
            enrollment.dis_score,
            enrollment.agdu_score,
            enrollment.agnd_score
        )                                                       as TYPE_SCORE,

        -- ALR Table 1-1 EnrollFlag for this month (cms_alr_connector
        -- enrollment.enroll_flag): 1 ESRD, 2 Disabled, 3 Aged/Dual,
        -- 4 Aged/Non-Dual. Any other value types nothing.
        {{ enroll_flag_type('cast(enrollment.enroll_flag as integer)') }}
                                                                as ENROLL_FLAG_TYPE,

        case substring(cast(enrollment.bene_member_month as {{ dbt.type_string() }}), 5, 2)
            when '01' then enrollment.bene_rsk_r_scre_01
            when '02' then enrollment.bene_rsk_r_scre_02
            when '03' then enrollment.bene_rsk_r_scre_03
            when '04' then enrollment.bene_rsk_r_scre_04
            when '05' then enrollment.bene_rsk_r_scre_05
            when '06' then enrollment.bene_rsk_r_scre_06
            when '07' then enrollment.bene_rsk_r_scre_07
            when '08' then enrollment.bene_rsk_r_scre_08
            when '09' then enrollment.bene_rsk_r_scre_09
            when '10' then enrollment.bene_rsk_r_scre_10
            when '11' then enrollment.bene_rsk_r_scre_11
            when '12' then enrollment.bene_rsk_r_scre_12
        end                                                     as MONTHLY_SCORE,

        cast(enrollment.file_name as {{ dbt.type_string() }})   as FILE_NAME,
        cast(enrollment.file_date as date)                      as FILE_DATE,
        alr_files_pinned.DELIVERY_PERFORMANCE_YEAR,
        alr_files_pinned.REPORT_YEAR,
        coalesce(
            alr_files_pinned.IS_PINNED_DELIVERY
            and substring(cast(enrollment.bene_member_month as {{ dbt.type_string() }}), 1, 4)
                = alr_files_pinned.REPORT_YEAR_STR,
            false
        )                                                       as IS_PINNED_OWN_YEAR
    from {{ ref('cms_aalr_connector', 'enrollment') }} as enrollment
    inner join mbi_resolved
        on mbi_resolved.BENE_MBI_ID = cast(enrollment.current_bene_mbi_id as {{ dbt.type_string() }})
    left join alr_files_pinned
        on alr_files_pinned.FILE_NAME = cast(enrollment.file_name as {{ dbt.type_string() }})
    where enrollment.current_bene_mbi_id is not null
      and mbi_resolved.PERSON_ID is not null

),

-- One row per person-month: a pinned own-year row first, so the month is
-- assigned exactly when its top row is one. A month only another delivery
-- covers keeps its latest-delivered row, for the enrollment flag only.
-- A NULL or 0 flag on that row does not fall through to another row's flag;
-- ALR v1.1.0 requires 1-4, so it cannot occur. Since the flag types first
-- (TUVA-162), the score-column step types a month only on such a row.
alr_month as (

    select *
    from (
        select
            assignment_resolved.*,
            row_number() over (
                partition by PERSON_ID, YEAR_MONTH
                order by
                    case when IS_PINNED_OWN_YEAR then 0 else 1 end,
                    FILE_DATE desc nulls last,
                    case when MBI_CROSSWALK_SOURCE = 'direct' then 0 else 1 end,
                    FILE_NAME desc,
                    BENE_MBI_ID desc
            )                                                   as ASSIGNMENT_RANK
        from assignment_resolved
    ) as ranked
    where ASSIGNMENT_RANK = 1

),

-- Join the spine to alr_month once. Assignment-only fields are gated on
-- IS_PINNED_OWN_YEAR, while ENROLL_FLAG_TYPE also applies from an off-year
-- row when no pinned own-year row exists.
member_months_alr as (

    select
        member_months.PERSON_ID,
        member_months.DATA_SOURCE,
        member_months.YEAR_MONTH,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.BENE_MBI_ID end
                                                                as ALR_BENE_MBI_ID,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.MBI_CROSSWALK_SOURCE end
                                                                as MBI_CROSSWALK_SOURCE,
        coalesce(alr_month.IS_PINNED_OWN_YEAR, false)           as IS_ASSIGNED,
        case
            when alr_month.IS_PINNED_OWN_YEAR and alr_month.NEW_ENROLLEE = 1 then true
            when alr_month.IS_PINNED_OWN_YEAR and alr_month.NEW_ENROLLEE = 0 then false
        end                                                     as IS_NEW_ENROLLEE,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.ASSIGNMENT_TYPE end
                                                                as ASSIGNMENT_TYPE,
        coalesce(
            alr_month.ENROLL_FLAG_TYPE,
            case when alr_month.IS_PINNED_OWN_YEAR then alr_month.SCORE_COLUMN_TYPE end
        )                                                       as ALR_ENROLLMENT_TYPE,
        case
            when alr_month.ENROLL_FLAG_TYPE is not null
                then 'assignment_list_enroll_flag'
            when alr_month.IS_PINNED_OWN_YEAR and alr_month.SCORE_COLUMN_TYPE is not null
                then 'assignment_list_score_column'
        end                                                     as ALR_ENROLLMENT_TYPE_SOURCE,
        case when alr_month.IS_PINNED_OWN_YEAR
            then coalesce(alr_month.TYPE_SCORE, alr_month.MONTHLY_SCORE)
        end                                                     as RISK_SCORE,
        case
            when alr_month.IS_PINNED_OWN_YEAR and alr_month.TYPE_SCORE is not null
                then 'assignment_list_type_score'
            when alr_month.IS_PINNED_OWN_YEAR and alr_month.MONTHLY_SCORE is not null
                then 'assignment_list_monthly_score'
        end                                                     as RISK_SCORE_SOURCE,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.HCC_VERSION end
                                                                as HCC_VERSION,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.DELIVERY_PERFORMANCE_YEAR end
                                                                as ALR_DELIVERY_PERFORMANCE_YEAR,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.REPORT_YEAR end
                                                                as ALR_REPORT_YEAR,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.FILE_NAME end
                                                                as ALR_FILE_NAME,
        case when alr_month.IS_PINNED_OWN_YEAR then alr_month.FILE_DATE end
                                                                as ALR_FILE_DATE
    from member_months
    left join alr_month
        on alr_month.PERSON_ID = member_months.PERSON_ID
        and alr_month.YEAR_MONTH = member_months.YEAR_MONTH

),

-- Only member-months whose type did not resolve from the assignment list
-- enter the eligibility range join.
eligibility_needed as (

    select
        PERSON_ID,
        DATA_SOURCE,
        YEAR_MONTH,
        cast({{ dbt.concat(["substring(YEAR_MONTH, 1, 4)", "'-'", "substring(YEAR_MONTH, 5, 2)", "'-01'"]) }} as date)
                                                                as MONTH_START
    from member_months_alr
    where ALR_ENROLLMENT_TYPE is null

),

eligibility as (

    select
        cast(person_id as {{ dbt.type_string() }})                          as PERSON_ID,
        cast(data_source as {{ dbt.type_string() }})                        as DATA_SOURCE,
        cast(enrollment_start_date as date)                                 as ENROLLMENT_START_DATE,
        cast(enrollment_end_date as date)                                   as ENROLLMENT_END_DATE,
        cast(medicare_status_code as {{ dbt.type_string() }})               as MEDICARE_STATUS_CODE,
        cast(original_reason_entitlement_code as {{ dbt.type_string() }})   as ORIGINAL_REASON_ENTITLEMENT_CODE,
        cast(dual_status_code as {{ dbt.type_string() }})                   as DUAL_STATUS_CODE
    from {{ ref('the_tuva_project', 'core__eligibility') }}

),

-- The eligibility span overlapping the month, latest-starting span first when
-- more than one does, which is how Tuva itself counts a member-month.
-- Dual status arrives as a CMS dual status code from the CCLF demographics,
-- or as the assignment list's person-year dual fraction where the CCLF
-- connector had one; a fraction of at least one half is dual. The Shared
-- Savings Program counts four codes as dual eligible: 01 QMB, 02 QMB-plus,
-- 04 SLMB-plus and 08 other full-benefit dual (Shared Savings and Losses,
-- Assignment and Quality Performance Standard Methodology, "Dual eligible
-- for Medicare and Medicaid"). The partial-benefit codes 03 SLMB-only,
-- 05 QDWI and 06 QI, and 09 other dual without Medicaid, are not dual to
-- the program, so they split aged as aged/non-dual, as 00, 99 and NA do.
eligibility_dual as (

    select
        PERSON_ID,
        DATA_SOURCE,
        YEAR_MONTH,
        MEDICARE_STATUS_CODE,
        ORIGINAL_REASON_ENTITLEMENT_CODE,
        case
            when DUAL_STATUS_CODE in ('01', '02', '04', '08')                           then true
            when {{ cast_numeric_or_null('DUAL_STATUS_CODE') }} >= 0.5
             and {{ cast_numeric_or_null('DUAL_STATUS_CODE') }} <= 1                    then true
            else false
        end                                                     as IS_DUAL
    from (
        select
            eligibility_needed.PERSON_ID,
            eligibility_needed.DATA_SOURCE,
            eligibility_needed.YEAR_MONTH,
            eligibility.MEDICARE_STATUS_CODE,
            eligibility.ORIGINAL_REASON_ENTITLEMENT_CODE,
            eligibility.DUAL_STATUS_CODE,
            row_number() over (
                partition by eligibility_needed.PERSON_ID, eligibility_needed.DATA_SOURCE, eligibility_needed.YEAR_MONTH
                order by
                    eligibility.ENROLLMENT_START_DATE desc,
                    eligibility.ENROLLMENT_END_DATE desc nulls last,
                    eligibility.MEDICARE_STATUS_CODE,
                    eligibility.ORIGINAL_REASON_ENTITLEMENT_CODE,
                    eligibility.DUAL_STATUS_CODE
            )                                                   as SPAN_RANK
        from eligibility_needed
        inner join eligibility
            on eligibility.PERSON_ID = eligibility_needed.PERSON_ID
            and eligibility.DATA_SOURCE = eligibility_needed.DATA_SOURCE
            and eligibility.ENROLLMENT_START_DATE <= {{ dbt.last_day('eligibility_needed.MONTH_START', 'month') }}
            and coalesce(eligibility.ENROLLMENT_END_DATE, eligibility_needed.MONTH_START) >= eligibility_needed.MONTH_START
    ) as ranked
    where SPAN_RANK = 1

),

eligibility_type as (

    select
        PERSON_ID,
        DATA_SOURCE,
        YEAR_MONTH,
        case
            when MEDICARE_STATUS_CODE in ('11', '21', '31')         then 'esrd'
            when MEDICARE_STATUS_CODE = '20'                        then 'disabled'
            when MEDICARE_STATUS_CODE = '10' and IS_DUAL            then 'aged_dual'
            when MEDICARE_STATUS_CODE = '10'                        then 'aged_non_dual'
            when ORIGINAL_REASON_ENTITLEMENT_CODE in ('2', '3')     then 'esrd'
            when ORIGINAL_REASON_ENTITLEMENT_CODE = '1'             then 'disabled'
            when IS_DUAL                                            then 'aged_dual'
            else                                                         'aged_non_dual'
        end                                                     as ENROLLMENT_TYPE
    from eligibility_dual

)

select
    member_months_alr.PERSON_ID                                 as PERSON_ID,
    member_months_alr.DATA_SOURCE                               as DATA_SOURCE,
    member_months_alr.YEAR_MONTH                                as YEAR_MONTH,
    member_months_alr.ALR_BENE_MBI_ID                           as ALR_BENE_MBI_ID,
    member_months_alr.MBI_CROSSWALK_SOURCE                      as MBI_CROSSWALK_SOURCE,
    member_months_alr.IS_ASSIGNED                               as IS_ASSIGNED,
    member_months_alr.IS_NEW_ENROLLEE                           as IS_NEW_ENROLLEE,
    member_months_alr.ASSIGNMENT_TYPE                           as ASSIGNMENT_TYPE,

    coalesce(
        member_months_alr.ALR_ENROLLMENT_TYPE,
        eligibility_type.ENROLLMENT_TYPE
    )                                                           as ENROLLMENT_TYPE,

    coalesce(
        member_months_alr.ALR_ENROLLMENT_TYPE_SOURCE,
        case when eligibility_type.ENROLLMENT_TYPE is not null then 'eligibility_codes' end
    )                                                           as ENROLLMENT_TYPE_SOURCE,

    member_months_alr.RISK_SCORE                                as RISK_SCORE,
    member_months_alr.RISK_SCORE_SOURCE                         as RISK_SCORE_SOURCE,
    member_months_alr.HCC_VERSION                               as HCC_VERSION,
    member_months_alr.ALR_DELIVERY_PERFORMANCE_YEAR             as ALR_DELIVERY_PERFORMANCE_YEAR,
    member_months_alr.ALR_REPORT_YEAR                           as ALR_REPORT_YEAR,
    member_months_alr.ALR_FILE_NAME                             as ALR_FILE_NAME,
    member_months_alr.ALR_FILE_DATE                             as ALR_FILE_DATE

from member_months_alr

left join eligibility_type
    on eligibility_type.PERSON_ID = member_months_alr.PERSON_ID
    and eligibility_type.DATA_SOURCE = member_months_alr.DATA_SOURCE
    and eligibility_type.YEAR_MONTH = member_months_alr.YEAR_MONTH
