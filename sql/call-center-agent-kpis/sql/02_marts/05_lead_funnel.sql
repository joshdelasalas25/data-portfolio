-- How leads get reached: by attempt number, by speed to lead, and by hour of the week.

-- Contact and qualification by attempt. The running share answers "what do we lose if we stop at N attempts?"
CREATE OR REPLACE TABLE marts.contact_by_attempt AS
SELECT
    attempt_number,
    count(*)                                                       AS dials,
    count(*) FILTER (WHERE is_contact)                             AS contacts,
    round(count(*) FILTER (WHERE is_contact) / count(*), 3)        AS contact_rate,
    count(*) FILTER (WHERE is_qualified)                           AS qualified,
    round(sum(count(*) FILTER (WHERE is_qualified)) OVER (ORDER BY attempt_number)
        / sum(count(*) FILTER (WHERE is_qualified)) OVER (), 3)    AS cumulative_share_of_qualified
FROM marts.fct_calls
GROUP BY attempt_number
ORDER BY attempt_number;

-- Speed to lead, for leads that arrive one at a time (web forms and referrals; lists load in bulk).
CREATE OR REPLACE TABLE marts.speed_to_lead AS
WITH per_lead AS (
    SELECT
        lead_id,
        any_value(minutes_to_first_dial)                        AS minutes_to_first_dial,
        bool_or(is_contact) FILTER (WHERE attempt_number = 1)   AS reached_on_first_dial,
        bool_or(is_qualified)                                   AS qualified
    FROM marts.fct_calls
    WHERE source IN ('Web form', 'Referral')
    GROUP BY lead_id
)
SELECT
    CASE
        WHEN minutes_to_first_dial < 5    THEN '1. under 5 minutes'
        WHEN minutes_to_first_dial < 60   THEN '2. 5 to 59 minutes'
        WHEN minutes_to_first_dial < 1440 THEN '3. 1 to 24 hours'
        ELSE                                   '4. over 24 hours'
    END                                                  AS time_to_first_dial,
    count(*)                                             AS leads,
    round(avg(reached_on_first_dial::INTEGER), 3)        AS first_dial_contact_rate,
    round(avg(qualified::INTEGER), 3)                    AS qualified_rate
FROM per_lead
GROUP BY ALL
ORDER BY 1;

-- Contact rate by weekday and hour: when to schedule the most dialing.
CREATE OR REPLACE TABLE marts.contact_heatmap AS
SELECT
    isodow(call_ts)                                         AS weekday_num,
    dayname(call_ts)                                        AS weekday,
    hour(call_ts)                                           AS hour,
    count(*)                                                AS dials,
    round(count(*) FILTER (WHERE is_contact) / count(*), 3) AS contact_rate
FROM marts.fct_calls
GROUP BY ALL
HAVING count(*) >= 50          -- a handful of dials just after 17:00 is too few to read as a rate
ORDER BY weekday_num, hour;
