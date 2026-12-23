-- The cleanup ledger: one row per (source feed, cleanup rule), so the analytics
-- team can show what the raw feeds shipped and what staging did about it.
-- `rows_affected` is counted against the raw feed, before the rule ran.
--
-- `primary_staging_model` is the feed-level staging model (one per feed, used
-- for the raw-vs-staged row counts). `staged_model` is rule-level: the model
-- whose logic actually implements that specific rule, which is sometimes an
-- intermediate model reading the staging output rather than the staging model
-- itself.

with
    feeds as (
        select
            'raw_play_sessions' as source_feed,
            'stg_play_sessions' as primary_staging_model,
            (select count(*) from {{ ref("raw_play_sessions") }}) as raw_rows,
            (select count(*) from {{ ref("stg_play_sessions") }}) as staged_rows,
            (select max(cast(_loaded_at as timestamp)) from {{ ref("raw_play_sessions") }}) as loaded_at
        union all
        select
            'raw_transactions',
            'stg_transactions',
            (select count(*) from {{ ref("raw_transactions") }}),
            (select count(*) from {{ ref("stg_transactions") }}),
            (select max(cast(_loaded_at as timestamp)) from {{ ref("raw_transactions") }})
        union all
        select
            'raw_players',
            'stg_players',
            (select count(*) from {{ ref("raw_players") }}),
            (select count(*) from {{ ref("stg_players") }}),
            (select max(cast(_loaded_at as timestamp)) from {{ ref("raw_players") }})
        union all
        select
            'raw_high_scores',
            'stg_high_scores',
            (select count(*) from {{ ref("raw_high_scores") }}),
            (select count(*) from {{ ref("stg_high_scores") }}),
            (select max(cast(_loaded_at as timestamp)) from {{ ref("raw_high_scores") }})
        union all
        select
            'raw_titles',
            'stg_titles',
            (select count(*) from {{ ref("raw_titles") }}),
            (select count(*) from {{ ref("stg_titles") }}),
            (select max(cast(_loaded_at as timestamp)) from {{ ref("raw_titles") }})
        union all
        select
            'raw_releases',
            'stg_releases',
            (select count(*) from {{ ref("raw_releases") }}),
            (select count(*) from {{ ref("stg_releases") }}),
            (select max(cast(_loaded_at as timestamp)) from {{ ref("raw_releases") }})
    ),

    rules as (
        select
            'raw_play_sessions' as source_feed,
            'stg_play_sessions' as staged_model,
            'Duplicate session_id' as rule_name,
            'dropped' as rule_action,
            (
                select count(*) - count(distinct session_id)
                from {{ ref("raw_play_sessions") }}
            ) as rows_affected
        union all
        select
            'raw_play_sessions',
            'stg_play_sessions',
            'Country code normalized',
            'repaired',
            (
                select count(*)
                from {{ ref("raw_play_sessions") }}
                where trim(country_code) <> country_code or country_code <> upper(country_code)
            )
        union all
        select
            'raw_play_sessions',
            'stg_play_sessions',
            'Crash session with no end timestamp',
            'flagged',
            (select count(*) from {{ ref("raw_play_sessions") }} where session_end_at is null)
        union all
        select
            'raw_play_sessions',
            -- The exclusion happens in int_play_sessions_enriched's is_valid_session flag,
            -- not in stg_play_sessions, which passes duration_seconds through untouched.
            'int_play_sessions_enriched',
            'Idle-duration outlier',
            'flagged',
            (
                select count(*)
                from {{ ref("raw_play_sessions") }}
                where duration_seconds > {{ var("valid_session_max_seconds") }}
            )
        union all
        select
            'raw_transactions',
            'stg_transactions',
            -- Universal: to_utc runs on every row regardless of content, so this converts
            -- a representation, it does not repair a defect found in some rows and not others.
            'Local timestamp converted to UTC',
            'converted',
            (select count(*) from {{ ref("raw_transactions") }})
        union all
        select
            'raw_transactions',
            -- signed_net_amount, which flips the sign, is called in int_transactions —
            -- stg_transactions passes gross_amount_usd through unsigned.
            'int_transactions',
            'Refund stored as a positive amount',
            'repaired',
            (
                select count(*)
                from {{ ref("raw_transactions") }}
                where transaction_type in ('refund', 'chargeback')
            )
        union all
        select
            'raw_transactions',
            'stg_transactions',
            -- Structural, not a defect: every premium_purchase row arrives with a blank
            -- sku_id because premium purchases aren't a catalog SKU, so this is a
            -- format conversion (blank string to NULL), not a repair of dirty data.
            'Blank sku_id normalized to NULL',
            'converted',
            (
                select count(*)
                from {{ ref("raw_transactions") }}
                where coalesce(trim(sku_id), '') = ''
            )
        union all
        select
            'raw_players',
            'stg_players',
            'Country code normalized',
            'repaired',
            (
                select count(*)
                from {{ ref("raw_players") }}
                where trim(country_code) <> country_code or country_code <> upper(country_code)
            )
        union all
        select
            'raw_players',
            'stg_players',
            'Acquisition channel normalized',
            'repaired',
            (
                select count(*)
                from {{ ref("raw_players") }}
                where lower(replace(trim(acquisition_channel), ' ', '_')) <> acquisition_channel
            )
        union all
        select
            'raw_high_scores',
            'stg_high_scores',
            'Submission flagged for cheating',
            'flagged',
            (select count(*) from {{ ref("raw_high_scores") }} where flagged_for_cheating)
        union all
        select
            'raw_high_scores',
            'stg_high_scores',
            'Submission never verified',
            'flagged',
            (select count(*) from {{ ref("raw_high_scores") }} where not is_verified)
        union all
        select
            'raw_titles',
            'stg_titles',
            'Whitespace trimmed on names and labels',
            'repaired',
            (
                select count(*)
                from {{ ref("raw_titles") }}
                where trim(title_name) <> title_name
                    or trim(genre) <> genre
                    or trim(sub_genre) <> sub_genre
                    or trim(internal_team) <> internal_team
                    or trim(engine) <> engine
            )
        union all
        select
            'raw_releases',
            'stg_releases',
            'Whitespace trimmed on release notes',
            'repaired',
            (select count(*) from {{ ref("raw_releases") }} where trim(release_notes) <> release_notes)
    )

select
    r.source_feed,
    r.staged_model,
    f.primary_staging_model,
    r.rule_name,
    r.rule_action,
    r.rows_affected,
    f.raw_rows,
    f.staged_rows,
    f.raw_rows - f.staged_rows as rows_dropped,
    f.loaded_at,
    r.rows_affected * 1.0 / nullif(f.raw_rows, 0) as share_of_feed
from rules r
join feeds f on f.source_feed = r.source_feed
