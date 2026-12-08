-- Dimensions for the Power BI star schema.

CREATE OR REPLACE TABLE marts.dim_payer AS
SELECT payer_id, payer_name, payer_type
FROM staging.payers;

CREATE OR REPLACE TABLE marts.dim_provider AS
SELECT provider_id, provider_name, specialty, state
FROM staging.providers;

-- Calendar from the first service date to the as-of date. Power BI marks this as the date table.
CREATE OR REPLACE TABLE marts.dim_date AS
SELECT
    d::DATE                          AS date,
    year(d)                          AS year,
    quarter(d)                       AS quarter,
    month(d)                         AS month_number,
    strftime(d, '%b')                AS month_name,
    strftime(d, '%Y-%m')             AS year_month,
    date_trunc('month', d)::DATE     AS month_start,
    isodow(d)                        AS iso_weekday,
    isodow(d) IN (6, 7)              AS is_weekend
FROM range(
    (SELECT min(service_date) FROM staging.claims),
    getvariable('as_of_date')::DATE + INTERVAL 1 DAY,
    INTERVAL 1 DAY
) AS t(d);
