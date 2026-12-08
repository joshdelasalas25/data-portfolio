-- AI generation cost by provider and model. cost_per_unit = per second of video, or per image.
SET NOCOUNT ON;

DROP TABLE IF EXISTS build.ai_cost_monthly, build.provider_comparison;

SELECT
    CAST(DATETRUNC(month, usage_date) AS date)                    AS [month],
    provider,
    model,
    SUM(generations)                                              AS generations,
    ROUND(SUM(output_units), 1)                                   AS output_units,
    ROUND(SUM(cost_usd), 2)                                       AS cost,
    ROUND(CAST(SUM(cost_usd) AS float) / SUM(output_units), 4)    AS cost_per_unit
INTO build.ai_cost_monthly
FROM staging.ai_usage
GROUP BY DATETRUNC(month, usage_date), provider, model;

-- Same model on two providers: what each costs per unit, and what the year would have cost
-- if every unit had run on the cheaper one.
WITH by_provider AS (
    SELECT model, provider, SUM(output_units) AS units, SUM(cost_usd) AS cost,
           CAST(SUM(cost_usd) AS float) / SUM(output_units) AS unit_cost,
           COUNT(*) OVER (PARTITION BY model) AS providers_for_model
    FROM staging.ai_usage
    GROUP BY model, provider
),
ranked AS (
    SELECT *, ROW_NUMBER() OVER (PARTITION BY model ORDER BY unit_cost) AS price_rank
    FROM by_provider
),
cheapest AS (
    SELECT model, unit_cost AS best_unit_cost, provider AS cheapest_provider
    FROM ranked
    WHERE price_rank = 1
)
SELECT
    b.model,
    b.provider,
    ROUND(b.units, 0)                                                 AS output_units,
    ROUND(b.cost, 2)                                                  AS cost,
    ROUND(b.unit_cost, 4)                                             AS cost_per_unit,
    c.cheapest_provider,
    ROUND(CAST(b.cost AS float) - b.units * c.best_unit_cost, 2)      AS savings_if_moved
INTO build.provider_comparison
FROM by_provider AS b
JOIN cheapest AS c ON c.model = b.model
WHERE b.providers_for_model > 1;
GO
