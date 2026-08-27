CREATE DATABASE `IPL CRICKET ANALYTICS` ;
USE `IPL CRICKET ANALYTICS`;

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
SELECT * FROM MATCHES;
SELECT COUNT(*) FROM MATCHES;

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
SELECT * FROM DELIVERIES;
SELECT COUNT(*) FROM DELIVERIES;


-- Query 1 — Top 5 run-scorer per season (RANK, with a CTE)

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


-- Query 2 — Calculating strike rates for different phases of the innings (CASE + GROUP BY)(powerplay, middle, death)

WITH phased AS (
    SELECT *,
        CASE
            WHEN `Over` < 6 THEN 'Powerplay'
            WHEN `Over` < 16 THEN 'Middle'
            ELSE 'Death'
        END AS phase
    FROM DELIVERIES
)
SELECT Batter, phase,
       SUM(Batsman_runs) AS Runs,
       COUNT(*) AS Balls_faced,
       ROUND(SUM(Batsman_runs) * 100 / COUNT(*), 2) AS strike_rate
FROM Phased
GROUP BY Batter, phase
HAVING Balls_faced >= 30   -- filter out players with tiny sample sizes
ORDER BY phase, Strike_rate DESC;


-- Query 3 —  tracking the running total of runs ball-by-ball for a specific match(LAG + running total)

SELECT Match_id, `Over`, Ball, Batter, Batsman_runs,
       SUM(Batsman_runs) OVER (
           PARTITION BY Match_id ORDER BY `Over`, Ball
       ) AS Running_total,
       LAG(Batsman_runs) OVER (
           PARTITION BY Match_id ORDER BY `Over`, Ball
       ) AS Prev_ball_runs
FROM Deliveries
WHERE Match_id = 335982         -- sample match_id from  data
ORDER BY `Over`, Ball;


-- Query 4 — Bowler economy trend across a season (running average)

WITH Bowler_match_stats AS (
    SELECT Match_id, Bowler,
           SUM(Total_runs) AS Runs_conceded,
           -- Count only legal deliveries (exclude wides and no-balls) to get accurate overs
           SUM(CASE WHEN Extras_type NOT IN ('wides', 'noballs') OR Extras_type IS NULL THEN 1 ELSE 0 END) / 6 AS Overs_bowled
    FROM Deliveries
    GROUP BY Match_id, Bowler
)
SELECT Match_id, Bowler,
       --  using NULLIF just in case a bowler bowled 0 legal deliveries to avoid a divide-by-zero crash
       ROUND(Runs_conceded / NULLIF(Overs_bowled, 0), 2) AS Economy_this_match,
       ROUND(AVG(Runs_conceded / NULLIF(Overs_bowled, 0)) OVER (
           PARTITION BY Bowler ORDER BY Match_id
           ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
       ), 2) AS Running_avg_economy
FROM Bowler_match_stats
ORDER BY Bowler, Match_id;


-- Query 5 — finding the most consistent batters based on true average and standard deviation (standard deviation, MySQL's STDDEV_SAMP)
 
WITH Innings_runs AS (
    SELECT 
        d.Batter, 
        d.Match_id, 
        SUM(d.Batsman_runs) AS Runs_in_innings,
        -- checking if they actually got out so we can calculate a real cricket average
        MAX(CASE WHEN d.Player_dismissed = d.Batter THEN 1 ELSE 0 END) AS Was_dismissed
    FROM Deliveries d
    GROUP BY d.Batter, d.Match_id
)
SELECT 
    Batter,
    COUNT(*) AS Innings_played,
    -- calculating true average (total runs / total dismissals) (using NULLIF to prevent division by zero errors)
    ROUND(SUM(Runs_in_innings) / NULLIF(SUM(Was_dismissed), 0), 2) AS Avg_runs,
    ROUND(STDDEV_SAMP(Runs_in_innings), 2) AS Run_consistency
FROM Innings_runs
GROUP BY Batter
HAVING Innings_played >= 20      -- need at least 20 innings for the variance to mean anything
ORDER BY Run_consistency ASC, Avg_runs DESC
LIMIT 15;


-- Query 6 — Do consecutive dot balls create wickets? (Dot Ball Pressure concept)
-- Logic: Calculate the % of wickets that fall within 3 balls of 2+ consecutive dots.

WITH BallLevelData AS (
    -- 1. flagging every ball as a dot ball or a wicket
    SELECT 
        Match_id, 
        Inning, 
        `Over`, 
        Ball,
        Total_runs,
        -- If total_runs is 0, it's a dot ball
        CASE WHEN Total_runs = 0 THEN 1 ELSE 0 END AS is_dot,
        Is_wicket
    FROM Deliveries
),
PressureCheck AS (
    -- 2.  use of LAG() to look at the previous 2 deliveries for every ball bowled
    SELECT 
        Match_id,
        Inning,
        `Over`,
        Ball,
        Is_wicket,
        -- LAG(column, 1) looks 1 row back. LAG(column, 2) looks 2 rows back.
        LAG(is_dot, 1) OVER (PARTITION BY Match_id, Inning ORDER BY `Over`, Ball) AS Prev_ball_1_is_dot,
        LAG(is_dot, 2) OVER (PARTITION BY Match_id, Inning ORDER BY `Over`, Ball) AS Prev_ball_2_is_dot
    FROM BallLevelData
)
-- 3. percentage of wickets happened under "Pressure"(after 2+ dot balls)
SELECT 
    COUNT(CASE WHEN Is_wicket = 1 THEN 1 END) AS Total_wickets_analyzed,
    
    COUNT(CASE WHEN Is_wicket = 1 
                AND Prev_ball_1_is_dot = 1 
                AND Prev_ball_2_is_dot = 1 
          THEN 1 END) AS Pressure_wickets,
          
    ROUND(
        COUNT(CASE WHEN Is_wicket = 1 AND Prev_ball_1_is_dot = 1 AND Prev_ball_2_is_dot = 1 THEN 1 END) * 100 / 
        COUNT(CASE WHEN Is_wicket = 1 THEN 1 END)
    , 2) AS Pressure_wicket_percentage
FROM PressureCheck;


-- Query 7: Which batsman pairings have the highest strike rate when together?
-- Logic: Grouping by both batters to see who scores fastest together

SELECT 
    Batter AS primary_striker, 
    Non_striker AS partner, 
    SUM(Batsman_runs) AS partnership_runs,
    COUNT(Ball) AS balls_faced,
    ROUND((SUM(Batsman_runs) * 100) / COUNT(Ball), 2) AS partnership_strike_rate     -- Formula for Strike Rate: (Runs / Balls) * 100
FROM DELIVERIES

WHERE Extras_type IS NULL OR Extras_type != 'wides'      -- ignoring wide balls so they don't mess up the ball count math
GROUP BY Batter, Non_striker
HAVING balls_faced >= 150                                 -- Filter for pairs that have batted together enough for the data to be meaningful
ORDER BY partnership_strike_rate DESC
LIMIT 15;

-- Query 8: Checking if bowling too many extras caused teams to lose close games.(Cost of Indiscipline)
-- Logic: Filter close games, map the losing team, and summarize their conceded extras.
--  getting the total extras bowled by each team per match
WITH MatchExtras AS (
    SELECT 
        Match_id,
        Bowling_team,
        SUM(Extra_runs) AS total_extras_conceded
    FROM DELIVERIES
    GROUP BY Match_id, Bowling_team
)
SELECT 
    m.Id AS match_id,
    m.Season,
    m.Winner AS winning_team,
    e.Bowling_team AS losing_team,
    CAST(m.Result_margin AS UNSIGNED) AS loss_margin,
    e.total_extras_conceded AS extras_given_by_loser,
    CASE 
        WHEN e.total_extras_conceded >= CAST(m.Result_margin AS UNSIGNED) THEN 'Extras cost the game'
        ELSE 'Lost on merit' 
    END AS game_verdict
FROM MATCHES m
JOIN MatchExtras e ON m.Id = e.Match_id

-- narrowing it down to games won by 5 runs or less
WHERE m.Result = 'runs'
  AND CAST(m.Result_margin AS UNSIGNED) BETWEEN 1 AND 5
  AND e.Bowling_team != m.Winner
ORDER BY loss_margin ASC;

