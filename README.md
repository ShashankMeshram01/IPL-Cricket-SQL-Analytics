# IPL Cricket Analytics — SQL

Advanced SQL analysis of 17 seasons of IPL cricket (2008–2024) using window functions,
CTEs, and derived metrics — going beyond basic aggregation to answer questions a simple
`SELECT`/`JOIN`/`GROUP BY` can't.

## The Questions This Project Answers

- Who are the top run-scorers each season, not just across all-time?
- How does a batsman's strike rate change across the three phases of a T20 innings
  (Powerplay, Middle, Death)?
- Which bowlers are improving or declining in economy rate across a season?
- Who are the **most consistent** batsmen — not just the highest-scoring, but the most
  reliable innings after innings?

That last question is the one I'm proudest of, for a reason described below.

## Dataset

[IPL Complete Dataset (2008–2024)](https://www.kaggle.com/datasets/patrickb1912/ipl-complete-dataset-20082020) — `matches.csv` (per-match results) and `deliveries.csv`
(ball-by-ball data, ~260K+ rows).

## Tech

MySQL 8.0 (window functions require MySQL 8+) · MySQL Workbench

## Schema

```sql
CREATE TABLE matches (
    id INT PRIMARY KEY, season INT, city VARCHAR(50), date DATE,
    team1 VARCHAR(50), team2 VARCHAR(50), toss_winner VARCHAR(50),
    toss_decision VARCHAR(10), result VARCHAR(20), winner VARCHAR(50),
    win_by_runs INT, win_by_wickets INT, player_of_match VARCHAR(50), venue VARCHAR(100)
);

CREATE TABLE deliveries (
    match_id INT, inning INT, batting_team VARCHAR(50), bowling_team VARCHAR(50),
    `over` INT, ball INT, batsman VARCHAR(50), non_striker VARCHAR(50), bowler VARCHAR(50),
    wide_runs INT, bye_runs INT, legbye_runs INT, noball_runs INT, penalty_runs INT,
    batsman_runs INT, extra_runs INT, total_runs INT,
    player_dismissed VARCHAR(50), dismissal_kind VARCHAR(30), fielder VARCHAR(50)
);
```

## Key Queries & Findings

### 1. Top run-scorer per season (`RANK()` + CTE)
```sql
WITH batsman_season_runs AS (
    SELECT m.season, d.batsman, SUM(d.batsman_runs) AS total_runs
    FROM deliveries d JOIN matches m ON d.match_id = m.id
    GROUP BY m.season, d.batsman
),
ranked AS (
    SELECT season, batsman, total_runs,
           RANK() OVER (PARTITION BY season ORDER BY total_runs DESC) AS run_rank
    FROM batsman_season_runs
)
SELECT * FROM ranked WHERE run_rank <= 5 ORDER BY season, run_rank;
```
*Finding:* [add your top scorer per season once you run it — e.g. "Virat Kohli led scoring in 2016 with X runs"]

### 2. Strike rate by innings phase (`CASE` + `GROUP BY`)
Powerplay (overs 1–6) vs. Middle (7–16) vs. Death (17–20) — the phase cutoffs reflect actual
T20 game structure (fielding restrictions lift after over 6; batsmen typically attack again
in the death overs), not an arbitrary split.

*Finding:* [add your finding — e.g. "X's strike rate jumps 40 points in the death overs vs. middle overs"]

### 3. Bowler economy trend across a season (running average)
Uses `AVG() OVER (... ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)` to track whether a
bowler's economy is improving or declining match-to-match within a season.

### 4. Most consistent batsmen — corrected batting average (`STDDEV_SAMP`)

```sql
WITH innings_runs AS (
    SELECT m.season, d.match_id, d.inning, d.batsman,
           SUM(d.batsman_runs) AS runs_in_innings,
           MAX(CASE WHEN d.player_dismissed = d.batsman THEN 1 ELSE 0 END) AS was_dismissed
    FROM deliveries d JOIN matches m ON d.match_id = m.id
    GROUP BY m.season, d.match_id, d.inning, d.batsman
)
SELECT batsman,
       COUNT(*) AS innings_played,
       SUM(was_dismissed) AS dismissals,
       SUM(runs_in_innings) AS total_runs,
       ROUND(SUM(runs_in_innings) * 1.0 / NULLIF(SUM(was_dismissed), 0), 2) AS batting_average,
       ROUND(STDDEV_SAMP(runs_in_innings), 2) AS run_consistency
FROM innings_runs
GROUP BY batsman
HAVING innings_played >= 20
ORDER BY run_consistency ASC, batting_average DESC
LIMIT 15;
```

**A note on this one, because it's the most interesting part of the project:** my first
version of this query computed "batting average" as `AVG(runs_in_innings)` — total runs
divided by innings played. That's wrong. Real cricket batting average is runs divided by
**dismissals**, not innings played — dividing by innings played penalizes players who are
frequently *not out* (finishers, lower-order batsmen), since their undefeated runs get
averaged down as if every innings ended in a dismissal. I caught this and rebuilt the query
to track dismissals explicitly via the `player_dismissed` column, using `NULLIF` to guard
against divide-by-zero for anyone never dismissed in the sample.

*Finding:* [add your actual most-consistent-batsmen list once you run it]

## What This Project Demonstrates

- CTEs, window functions (`RANK`, `LAG`, `SUM() OVER`, `AVG() OVER`), and aggregate functions
  (`STDDEV_SAMP`) beyond basic `SELECT`/`JOIN`/`GROUP BY`
- Translating a domain concept (T20 innings phases, cricket batting average) into correct SQL logic
- Catching and fixing a real analytical error rather than shipping the first version that ran without errors

## How to Run

1. Download the dataset from Kaggle (link above)
2. Create the schema (above) in MySQL 8.0+
3. Import both CSVs via MySQL Workbench's Table Data Import Wizard
4. Run the queries in `queries.sql`
