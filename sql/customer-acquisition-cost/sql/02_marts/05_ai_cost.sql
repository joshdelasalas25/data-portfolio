-- AI generation cost by provider and model. cost_per_unit = per second of video, or per image.

CREATE OR REPLACE TABLE marts.ai_cost_monthly AS
SELECT
    date_trunc('month', usage_date)::DATE           AS month,
    provider,
    model,
    sum(generations)                                AS generations,
    round(sum(output_units), 1)                     AS output_units,
    round(sum(cost_usd), 2)                         AS cost,
    round(sum(cost_usd) / sum(output_units), 4)     AS cost_per_unit
FROM staging.ai_usage
GROUP BY 1, 2, 3;

-- Same model on two providers: what each costs per unit, and what the year would have cost
-- if every unit had run on the cheaper one.
CREATE OR REPLACE TABLE marts.provider_comparison AS
WITH by_provider AS (
    SELECT model, provider, sum(output_units) AS units, sum(cost_usd) AS cost, sum(cost_usd) / sum(output_units) AS unit_cost
    FROM staging.ai_usage
    GROUP BY model, provider
),
cheapest AS (
    SELECT model, min(unit_cost) AS best_unit_cost, arg_min(provider, unit_cost) AS cheapest_provider
    FROM by_provider
    GROUP BY model
)
SELECT
    b.model,
    b.provider,
    round(b.units, 0)                                  AS output_units,
    round(b.cost, 2)                                   AS cost,
    round(b.unit_cost, 4)                              AS cost_per_unit,
    c.cheapest_provider,
    round(b.cost - b.units * c.best_unit_cost, 2)      AS savings_if_moved
FROM by_provider AS b
JOIN cheapest AS c USING (model)
WHERE b.model IN (SELECT model FROM by_provider GROUP BY model HAVING count(*) > 1);
