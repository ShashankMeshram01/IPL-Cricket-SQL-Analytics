# IPL Cricket Analytics — SQL

Advanced SQL analysis of IPL match and ball-by-ball data (2007/08–2024, ~1,095 matches and
260,000+ deliveries) using window functions, CTEs, and derived metrics — going beyond basic
aggregation to answer questions a simple `SELECT`/`JOIN`/`GROUP BY` can't.

## The Questions This Project Answers

- Who are the top run-scorers each season, not just across all-time?
- How does a batter's strike rate change across the three phases of a T20 innings
  (Powerplay, Middle, Death)?
- How does a match unfold ball-by-ball — what's the running score at any given point?
- Which bowlers are improving or declining in economy rate across a season?
- Who are the **most consistent** batters — not just the highest-scoring, but the most
  reliable innings after innings?
- Does bowling pressure (consecutive dot balls) actually create wickets?
- Which batting pairs score fastest together?
- Do sloppy extras actually cost teams close games?

The most consistent-batters query is the one I'm proudest of, for a reason described below.

## Dataset

[IPL Complete Dataset](https://www.kaggle.com/datasets/patrickb1912/ipl-complete-dataset-20082020) —
match-level results and ball-by-ball delivery data.

## Tech

MySQL 8.0 (window functions require MySQL 8+) · MySQL Workbench

## Schema

```sql
CREATE TABLE MATCHES (
    Id INT PRIMARY KEY,
    Season VARCHAR(20),
    City VARCHAR(50),
    Date VARCHAR(20),
    Match_type VARCHAR(30),
    Player_of_match VARCHAR(100),
    Venue VARCHAR(150),
    Team1 VARCHAR(100),
    Team2 VARCHAR(100),
    Toss_winner VARCHAR(100),
    Toss_decision VARCHAR(20),
    Winner VARCHAR(100),
    Result VARCHAR(20),
    Result_margin VARCHAR(20),
    Target_runs VARCHAR(20),
    Target_overs VARCHAR(20),
    Super_over VARCHAR(10),
    Method VARCHAR(30),
    Umpire1 VARCHAR(100),
    Umpire2 VARCHAR(100)
);

CREATE TABLE DELIVERIES (
    Match_id INT,
    Inning INT,
    Batting_team VARCHAR(100),
    Bowling_team VARCHAR(100),
    `OVER` INT,
    Ball INT,
    Batter VARCHAR(100),
    Bowler VARCHAR(100),
    Non_striker VARCHAR(100),
    Batsman_runs INT,
    Extra_runs INT,
    Total_runs INT,
    Extras_type VARCHAR(50),
    Is_wicket INT,
    Player_dismissed VARCHAR(100),
    Dismissal_kind VARCHAR(50),
    Fielder VARCHAR(100)
);
```

## Key Queries & Findings

### 1. Top 5 run-scorers per season (`RANK()` + CTE)
```sql
WITH Batsman_runs AS (
    SELECT m.Season, d.Batter, SUM(d.Batsman_runs) AS Total_runs
    FROM Deliveries d
    JOIN Matches m ON d.Match_id = m.Id
    GROUP BY m.Season, d.Batter
),
ranked AS (
    SELECT Season, Batter, Total_runs,
           RANK() OVER (PARTITION BY Season ORDER BY Total_runs DESC) AS Run_rank
    FROM Batsman_runs
)
SELECT * FROM Ranked WHERE Run_rank <= 5
ORDER BY Season, Run_rank;
```
*Finding:* Virat Kohli's 2016 season is the single highest season tally in the dataset —
973 runs, ahead of Shubman Gill's 890 in 2023 and Jos Buttler's 863 in 2022. Kohli, Shikhar
Dhawan, and David Warner are the most *recurring* names in the top-5 lists, each appearing
in 6 different seasons — showing up near the top isn't a one-off for them, it's a pattern
across nearly a decade.

### 2. Strike rate by innings phase (`CASE` + `GROUP BY`)
Powerplay (overs 0–5) vs. Middle (overs 6–15) vs. Death (overs 16+) — the cutoffs reflect
actual T20 game structure (fielding restrictions lift after over 6; batters typically attack
again in the death overs), not an arbitrary split. Filters out players with under 30 balls
faced in a phase so small samples don't skew the strike rate.

*Finding:* AB de Villiers shows the clearest phase acceleration of any recognizable name in
the data — a 117.6 strike rate in the Powerplay, climbing to 135.9 in the Middle, then
jumping to 223.8 in the Death overs (an 88-point jump from Middle to Death alone). JH Kallis
and MS Dhoni show a similar shape: modest through the middle overs, then a sharp gear change
once the field spreads out in the death overs.

### 3. Ball-by-ball running total for a single match (`LAG` + running total)
Uses `SUM() OVER` for a running score and `LAG()` to pull the previous ball's runs, ordered
by over and ball within a match — useful for reconstructing a match's scoring shape
delivery-by-delivery.

*Finding:* For match 335982 (the IPL's inaugural match, RCB vs. KKR, 18 Apr 2008), the
running total climbs from 1 after the very first ball to 268 by the end of the innings data
shown, with `Prev_ball_runs` correctly carrying forward the prior delivery's score at every
step — confirming the window function logic holds across a full innings, not just a handful
of rows.

### 4. Bowler economy trend across a season (running average)
Counts only legal deliveries (excludes wides/no-balls via `Extras_type`) to get accurate
overs bowled, then uses
`AVG() OVER (PARTITION BY Bowler ORDER BY Match_id ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)`
to track whether a bowler's economy is improving or declining match-to-match. `NULLIF` guards
against a divide-by-zero if a bowler bowled zero legal deliveries in a match.

*Finding:* Looking at bowlers with 100+ matches, career-long economy trends split into clear
groups. Improvers: Piyush Chawla's running economy fell from 19.00 after his first match to
8.47 by his last (a 10.5-run improvement), with Jaydev Unadkat and Dwayne Bravo also trending
down over their careers. Decliners: Ishant Sharma's running economy rose from 4.33 to 8.56,
and R Ashwin's from 3.50 to 7.43 — a reminder that a small early sample (a great debut match)
inflates an early economy figure that regresses hard as more matches come in.

### 5. Most consistent batters — corrected batting average (`STDDEV_SAMP`)
```sql
WITH Innings_runs AS (
    SELECT
        d.Batter,
        d.Match_id,
        SUM(d.Batsman_runs) AS Runs_in_innings,
        MAX(CASE WHEN d.Player_dismissed = d.Batter THEN 1 ELSE 0 END) AS Was_dismissed
    FROM Deliveries d
    GROUP BY d.Batter, d.Match_id
)
SELECT
    Batter,
    COUNT(*) AS Innings_played,
    ROUND(SUM(Runs_in_innings) / NULLIF(SUM(Was_dismissed), 0), 2) AS Avg_runs,
    ROUND(STDDEV_SAMP(Runs_in_innings), 2) AS Run_consistency
FROM Innings_runs
GROUP BY Batter
HAVING Innings_played >= 20
ORDER BY Run_consistency ASC, Avg_runs DESC
LIMIT 15;
```

**A note on this one, because it's the most interesting part of the project:** a naive
"batting average" as `AVG(Runs_in_innings)` — total runs divided by innings played — is
wrong. Real cricket batting average is runs divided by **dismissals**, not innings played;
dividing by innings played penalizes players who are frequently *not out* (finishers,
lower-order batters), since their undefeated runs get averaged down as if every innings
ended in a dismissal. This query tracks dismissals explicitly via `Player_dismissed`, using
`NULLIF` to guard against divide-by-zero for anyone never dismissed in the sample, then pairs
the corrected average with `STDDEV_SAMP` to separate high-scorers from *consistently*
high-scorers.

*Finding:* The raw query (min. 20 innings, no minimum average) surfaces mostly tail-end
bowlers — S Nadeem (2.79 avg, 2.01 std dev), RP Singh (3.71 avg, 2.16 std dev), Sandeep
Sharma, Ishant Sharma — which makes sense: batting last and getting out quickly for very
low scores is technically "consistent," just not useful. That's a real finding on its own —
raw standard deviation rewards low variance regardless of whether the underlying number is
good. Filtering to genuine batters (average ≥ 25 runs) instead surfaces a more meaningful
list: RA Jadeja (27.92 avg, 12.43 std dev over 180 innings) and R Tewatia (25.32 avg, 13.57
std dev) stand out as the most reliably-scoring batters once tail-enders are excluded — worth
noting as a caveat/extension in the write-up rather than treating the raw query output as
the final answer.

### 6. Dot-ball pressure — do consecutive dots create wickets?
Flags every ball as a dot (0 runs) or not, then uses `LAG(is_dot, 1)` and `LAG(is_dot, 2)`
partitioned by match and innings to check whether a wicket ball was preceded by two straight
dot balls. Reports what percentage of all wickets fell under that "pressure" condition.

*Finding:* Of 12,950 wickets analyzed, 1,567 (12.1%) fell immediately after two consecutive
dot balls. On its own that sounds like proof of "pressure" — but the base rate matters: dot
balls make up 34.7% of all deliveries in the dataset, so two dots in a row happen by pure
chance about 12.0% of the time (0.347²). The pressure-wicket rate (12.1%) is essentially
identical to that chance baseline — meaning this data does **not** support the idea that
consecutive dot balls meaningfully increase wicket probability. This is a more interesting
and more honest finding than a simple "yes, pressure works" headline would have been, and
it's worth stating in the README as the actual conclusion rather than just reporting the raw
12.1% in isolation.

### 7. Best-performing batting partnerships (strike rate together)
Groups by striker/non-striker pair, excluding wides from the ball count, to find which pairs
score fastest together. Filters to pairs with at least 150 balls faced together so the strike
rate reflects a real sample.

*Finding:* Travis Head and Abhishek Sharma top the list at a 218.82 strike rate together
(372 runs off 170 balls) — fitting, given both are known for aggressive powerplay batting for
Sunrisers Hyderabad. Glenn Maxwell/David Miller (210.58) and Sunil Narine/Chris Lynn (196.32)
round out the top three, all recent-era pairings, which tracks with T20 strike rates
climbing league-wide in the last few seasons compared to earlier ones.

### 8. Cost of indiscipline — do extras cost close games?
Sums extras conceded per team per match, then joins to matches decided by 5 runs or fewer to
flag whether the extras conceded by the losing side were greater than or equal to the losing
margin — a rough "extras cost the game" verdict vs. "lost on merit."

*Finding:* 59 of the 60 matches decided by 5 runs or fewer get flagged as "Extras cost the
game" under this query's logic — only one match (a 2018 game decided by margin considerations
where the loser conceded just 1 extra) is marked "Lost on merit." Worth being upfront about
in the write-up: because match margins here are capped at 5 and teams routinely concede more
than 5 extras in a T20 innings, the condition `extras >= margin` is true almost by
construction — so this finding says more about the query's threshold than about a genuine
"indiscipline caused the loss" relationship. A stronger version of this analysis would compare
the losing team's extras against their own season average, not just against the margin.

## What This Project Demonstrates

- CTEs, window functions (`RANK`, `LAG`, `SUM() OVER`, `AVG() OVER`), and aggregate functions
  (`STDDEV_SAMP`) beyond basic `SELECT`/`JOIN`/`GROUP BY`
- Translating domain concepts (T20 innings phases, cricket batting average, bowling pressure)
  into correct SQL logic
- Careful handling of edge cases: `NULLIF` for divide-by-zero guards, filtering out
  small-sample noise with `HAVING`, and excluding wides/no-balls where they'd distort a metric
- Catching and fixing a real analytical error (naive average vs. true cricket average) rather
  than shipping the first version that ran without errors

## How to Run

1. Download the dataset from Kaggle (link above)
2. Create the schema (above) in MySQL 8.0+
3. Import the match and delivery data into `MATCHES` and `DELIVERIES`
4. Run the queries in `IPL_CRICKET_ANALYTICS_SQL_SCRIPT.sql`
