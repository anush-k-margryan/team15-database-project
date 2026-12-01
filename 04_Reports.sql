-- =====================================================================
-- Team #15 - Faculty Evaluation & Student Feedback Platform
-- Phase 4 - Reports: real-life data operations from the Phase 3
--           Queries Specification (queries 1 - 14)
-- Run after 01_DDL.sql, 02_DML.sql and 03_PLpgSQL.sql
-- (query 10 uses the function fn_offering_avg_score from 03_PLpgSQL.sql).
--
-- Our generated data uses 2026-12-01 12:00 as "today". Queries that need
-- the current time take it from a small CTE (WITH today AS ...), so the
-- results are the same on every computer. In the real system this
-- would be CURRENT_TIMESTAMP.
-- =====================================================================


-- ---------------------------------------------------------------------
-- Query 1. Which evaluations can a student submit now?
-- User: student (here student 222)
-- Tables: ENROLLMENT, COURSE_OFFERING, EVALUATION_PERIOD, EVALUATION
-- Method: INNER JOIN + correlated NOT EXISTS (removes the evaluations
--         that are already submitted)
-- ---------------------------------------------------------------------
WITH today AS (SELECT '2026-12-01 12:00'::TIMESTAMP AS now_ts)
SELECT o.offering_id,
       o.section,
       p.period_id,
       p.closes_at
FROM enrollment en
JOIN course_offering o   ON o.offering_id = en.offering_id
JOIN evaluation_period p ON p.offering_id = o.offering_id
CROSS JOIN today
WHERE en.student_id = 222
  AND en.enrollment_status = 'enrolled'
  AND today.now_ts BETWEEN p.opens_at AND p.closes_at
  AND NOT EXISTS (SELECT 1
                  FROM evaluation e
                  WHERE e.enrollment_id = en.enrollment_id
                    AND e.period_id = p.period_id)
ORDER BY p.closes_at;


-- ---------------------------------------------------------------------
-- Query 2. What is offered in a selected term and who teaches it?
-- User: student, administrator (here Fall 2026)
-- Tables: COURSE, COURSE_OFFERING, FACULTY, ACADEMIC_TERM
-- Method: INNER JOIN
-- ---------------------------------------------------------------------
SELECT c.course_code,
       c.course_title,
       o.section,
       f.first_name || ' ' || f.last_name AS instructor,
       o.delivery_mode,
       o.meeting_schedule
FROM course_offering o
JOIN course c        ON c.course_id = o.course_id
JOIN faculty f       ON f.faculty_id = o.faculty_id
JOIN academic_term t ON t.term_id = o.term_id
WHERE t.semester = 'Fall' AND t.academic_year = 2026
ORDER BY c.course_code, o.section;


-- ---------------------------------------------------------------------
-- Query 3. Which evaluation periods got zero responses?
-- User: administrator (only closed periods)
-- Tables: COURSE, COURSE_OFFERING, EVALUATION_PERIOD, EVALUATION
-- Method: LEFT JOIN, so periods without evaluations are also in the
--         result (their evaluation columns are NULL)
-- ---------------------------------------------------------------------
WITH today AS (SELECT '2026-12-01 12:00'::TIMESTAMP AS now_ts)
SELECT p.period_id,
       c.course_code,
       o.section,
       p.closes_at
FROM evaluation_period p
JOIN course_offering o ON o.offering_id = p.offering_id
JOIN course c          ON c.course_id = o.course_id
LEFT JOIN evaluation e ON e.period_id = p.period_id
CROSS JOIN today
WHERE e.evaluation_id IS NULL
  AND p.closes_at < today.now_ts
ORDER BY p.closes_at DESC;


-- ---------------------------------------------------------------------
-- Query 4. Which departments have little evaluation activity?
-- User: management
-- Tables: DEPARTMENT, COURSE, COURSE_OFFERING, EVALUATION_PERIOD, EVALUATION
-- Method: RIGHT JOIN with DEPARTMENT on the right side, so departments
--         without any evaluations stay in the result with 0
-- ---------------------------------------------------------------------
SELECT d.dept_code,
       d.name,
       COUNT(e.evaluation_id) AS number_of_evaluations
FROM course c
JOIN course_offering o   ON o.course_id = c.course_id
JOIN evaluation_period p ON p.offering_id = o.offering_id
JOIN evaluation e        ON e.period_id = p.period_id
RIGHT JOIN department d  ON d.department_id = c.department_id
GROUP BY d.department_id, d.dept_code, d.name
HAVING COUNT(e.evaluation_id) < 50
ORDER BY number_of_evaluations, d.dept_code;


-- ---------------------------------------------------------------------
-- Query 5. Which faculty score higher than the average of their department?
-- User: management
-- Tables: FACULTY, FACULTY_DEPARTMENT, COURSE_OFFERING, EVALUATION_PERIOD,
--         EVALUATION, QUESTION_RESPONSE
-- Method: correlated subquery in HAVING. For every faculty member the
--         subquery finds the average of his or her PRIMARY department
--         (fd.department_id comes from the outer query).
-- ---------------------------------------------------------------------
SELECT f.faculty_id,
       f.first_name || ' ' || f.last_name AS faculty_name,
       fd.department_id                   AS primary_department,
       ROUND(AVG(r.score), 2)             AS faculty_average
FROM faculty f
JOIN faculty_department fd ON fd.faculty_id = f.faculty_id AND fd.appointment_type = 'primary'
JOIN course_offering o     ON o.faculty_id = f.faculty_id
JOIN evaluation_period p   ON p.offering_id = o.offering_id
JOIN evaluation e          ON e.period_id = p.period_id
JOIN question_response r   ON r.evaluation_id = e.evaluation_id
GROUP BY f.faculty_id, f.first_name, f.last_name, fd.department_id
HAVING AVG(r.score) > (SELECT AVG(r2.score)
                       FROM faculty_department fd2
                       JOIN course_offering o2   ON o2.faculty_id = fd2.faculty_id
                       JOIN evaluation_period p2 ON p2.offering_id = o2.offering_id
                       JOIN evaluation e2        ON e2.period_id = p2.period_id
                       JOIN question_response r2 ON r2.evaluation_id = e2.evaluation_id
                       WHERE fd2.department_id = fd.department_id
                         AND fd2.appointment_type = 'primary')
ORDER BY primary_department, faculty_average DESC;


-- ---------------------------------------------------------------------
-- Query 6. Which offerings have participation lower than average?
-- User: administrator, management (20 offerings with the lowest participation)
-- Tables: COURSE_OFFERING, ENROLLMENT, EVALUATION
-- Method: subquery in FROM (derived table "x" with participation per
--         offering) and a scalar subquery for the average participation
-- ---------------------------------------------------------------------
SELECT x.offering_id,
       x.enrolled_students,
       x.evaluations,
       x.participation_percent
FROM (SELECT o.offering_id,
             COUNT(en.enrollment_id) AS enrolled_students,
             COUNT(e.evaluation_id)  AS evaluations,
             ROUND(100.0 * COUNT(e.evaluation_id) / COUNT(en.enrollment_id), 1) AS participation_percent
      FROM course_offering o
      JOIN enrollment en     ON en.offering_id = o.offering_id AND en.enrollment_status = 'enrolled'
      LEFT JOIN evaluation e ON e.enrollment_id = en.enrollment_id
      GROUP BY o.offering_id) AS x
WHERE x.participation_percent <
      (SELECT AVG(y.rate)
       FROM (SELECT 100.0 * COUNT(e2.evaluation_id) / COUNT(en2.enrollment_id) AS rate
             FROM enrollment en2
             LEFT JOIN evaluation e2 ON e2.enrollment_id = en2.enrollment_id
             WHERE en2.enrollment_status = 'enrolled'
             GROUP BY en2.offering_id) AS y)
ORDER BY x.participation_percent, x.offering_id
LIMIT 20;


-- ---------------------------------------------------------------------
-- Query 7. Which questions get scores lower than the average of the term?
-- User: administrator, management (here Spring 2026)
-- Tables: ACADEMIC_TERM, COURSE_OFFERING, EVALUATION_PERIOD, EVALUATION,
--         QUESTION_RESPONSE, EVALUATION_QUESTION
-- Method: GROUP BY question text (the same question is used in many forms)
--         and a scalar subquery in HAVING with the average of the whole term
-- ---------------------------------------------------------------------
SELECT q.category,
       q.question_text,
       COUNT(r.response_id)   AS answers,
       ROUND(AVG(r.score), 2) AS question_average
FROM academic_term t
JOIN course_offering o     ON o.term_id = t.term_id
JOIN evaluation_period p   ON p.offering_id = o.offering_id
JOIN evaluation e          ON e.period_id = p.period_id
JOIN question_response r   ON r.evaluation_id = e.evaluation_id
JOIN evaluation_question q ON q.question_id = r.question_id
WHERE t.semester = 'Spring' AND t.academic_year = 2026
GROUP BY q.category, q.question_text
HAVING AVG(r.score) < (SELECT AVG(r2.score)
                       FROM academic_term t2
                       JOIN course_offering o2   ON o2.term_id = t2.term_id
                       JOIN evaluation_period p2 ON p2.offering_id = o2.offering_id
                       JOIN evaluation e2        ON e2.period_id = p2.period_id
                       JOIN question_response r2 ON r2.evaluation_id = e2.evaluation_id
                       WHERE t2.semester = 'Spring' AND t2.academic_year = 2026)
ORDER BY question_average;


-- ---------------------------------------------------------------------
-- Query 8. Which approved comments belong to a faculty member?
-- User: faculty member (here faculty 95)
-- Tables: FACULTY, COURSE_OFFERING, EVALUATION_PERIOD, EVALUATION, WRITTEN_FEEDBACK
-- Method: INNER JOIN + filter on 'approved'. We do NOT select any student
--         or enrollment columns, so the comments stay anonymous (rule 7).
-- ---------------------------------------------------------------------
SELECT f.first_name || ' ' || f.last_name AS faculty_name,
       o.offering_id,
       w.comment_text,
       w.created_at
FROM faculty f
JOIN course_offering o   ON o.faculty_id = f.faculty_id
JOIN evaluation_period p ON p.offering_id = o.offering_id
JOIN evaluation e        ON e.period_id = p.period_id
JOIN written_feedback w  ON w.evaluation_id = e.evaluation_id
WHERE f.faculty_id = 95
  AND w.visibility_status = 'approved'
ORDER BY w.created_at DESC;


-- ---------------------------------------------------------------------
-- Query 9. Which comments are waiting for moderation (oldest first)?
-- User: administrator (the first 20 in the queue)
-- Tables: WRITTEN_FEEDBACK, FEEDBACK_REVIEW
-- Method: LEFT JOIN, so comments that have no review yet are included
--         (review columns are NULL). Uses the partial index
--         idx_feedback_pending (created_at) from 03_PLpgSQL.sql.
-- ---------------------------------------------------------------------
SELECT w.feedback_id,
       w.created_at,
       w.comment_text
FROM written_feedback w
LEFT JOIN feedback_review fr ON fr.feedback_id = w.feedback_id
WHERE w.visibility_status = 'pending'
  AND fr.review_id IS NULL
ORDER BY w.created_at
LIMIT 20;


-- ---------------------------------------------------------------------
-- Query 10. How do the ratings of a course change between terms or instructors?
-- User: management (here course DS002-114)
-- Tables: COURSE, COURSE_OFFERING (two times), ACADEMIC_TERM, FACULTY,
--         and EVALUATION_PERIOD, EVALUATION, QUESTION_RESPONSE inside
--         fn_offering_avg_score
-- Method: SELF JOIN of COURSE_OFFERING: o1 is an offering in one term and
--         o2 is an offering of the SAME course in the next term.
--         The average is NULL when there are too few evaluations (rule 7).
-- ---------------------------------------------------------------------
SELECT c.course_code,
       t1.semester || ' ' || t1.academic_year      AS first_term,
       f1.last_name                                AS first_instructor,
       fn_offering_avg_score(o1.offering_id)       AS first_average,
       t2.semester || ' ' || t2.academic_year      AS next_term,
       f2.last_name                                AS next_instructor,
       fn_offering_avg_score(o2.offering_id)       AS next_average,
       fn_offering_avg_score(o2.offering_id)
         - fn_offering_avg_score(o1.offering_id)   AS change
FROM course_offering o1
JOIN course_offering o2 ON o2.course_id = o1.course_id
                       AND o2.term_id = o1.term_id + 1
JOIN course c           ON c.course_id = o1.course_id
JOIN academic_term t1   ON t1.term_id = o1.term_id
JOIN academic_term t2   ON t2.term_id = o2.term_id
JOIN faculty f1         ON f1.faculty_id = o1.faculty_id
JOIN faculty f2         ON f2.faculty_id = o2.faculty_id
WHERE c.course_code = 'DS002-114'
ORDER BY o1.term_id, o1.offering_id, o2.offering_id;


-- ---------------------------------------------------------------------
-- Query 11. Which students in the courses of a department did not
--           evaluate yet, when the period closes in the next two days?
-- User: administrator, for reminder emails (here department 39).
--       This is the same list as the reminder operation in Phase 3.
-- Tables: STUDENT, ENROLLMENT, COURSE_OFFERING, COURSE, EVALUATION_PERIOD, EVALUATION
-- Method: subquery with IN (the offerings of the department), the
--         two-day condition on closes_at, and NOT EXISTS on EVALUATION
-- ---------------------------------------------------------------------
WITH today AS (SELECT '2026-12-01 12:00'::TIMESTAMP AS now_ts,
                      '2026-12-03 12:00'::TIMESTAMP AS in_two_days)
SELECT s.student_id,
       s.first_name || ' ' || s.last_name AS student_name,
       s.email,
       c.course_code,
       o.section,
       p.closes_at
FROM student s
JOIN enrollment en       ON en.student_id = s.student_id
JOIN course_offering o   ON o.offering_id = en.offering_id
JOIN course c            ON c.course_id = o.course_id
JOIN evaluation_period p ON p.offering_id = o.offering_id
CROSS JOIN today
WHERE en.enrollment_status = 'enrolled'
  AND p.closes_at BETWEEN today.now_ts AND today.in_two_days
  AND o.offering_id IN (SELECT o2.offering_id
                        FROM course_offering o2
                        JOIN course c2 ON c2.course_id = o2.course_id
                        WHERE c2.department_id = 39)
  AND NOT EXISTS (SELECT 1
                  FROM evaluation e
                  WHERE e.enrollment_id = en.enrollment_id
                    AND e.period_id = p.period_id)
ORDER BY p.closes_at, c.course_code, student_name;


-- ---------------------------------------------------------------------
-- Query 12. Who are the top 3 faculty in each department in a term?
-- User: management (here Spring 2026, the last finished term)
-- Tables: FACULTY, COURSE, COURSE_OFFERING, ACADEMIC_TERM, EVALUATION_PERIOD,
--         EVALUATION, QUESTION_RESPONSE
-- Method: subquery in FROM + RANK() window function. The department is
--         the department of the course. Only faculty with at least 5
--         evaluations in the department are ranked.
-- ---------------------------------------------------------------------
SELECT x.department_id,
       x.ranking,
       x.faculty_name,
       x.evaluations,
       x.average_score
FROM (SELECT c.department_id,
             f.first_name || ' ' || f.last_name AS faculty_name,
             COUNT(DISTINCT e.evaluation_id)    AS evaluations,
             ROUND(AVG(r.score), 2)             AS average_score,
             RANK() OVER (PARTITION BY c.department_id ORDER BY AVG(r.score) DESC) AS ranking
      FROM course_offering o
      JOIN course c            ON c.course_id = o.course_id
      JOIN faculty f           ON f.faculty_id = o.faculty_id
      JOIN academic_term t     ON t.term_id = o.term_id
      JOIN evaluation_period p ON p.offering_id = o.offering_id
      JOIN evaluation e        ON e.period_id = p.period_id
      JOIN question_response r ON r.evaluation_id = e.evaluation_id
      WHERE t.semester = 'Spring' AND t.academic_year = 2026
      GROUP BY c.department_id, f.faculty_id, f.first_name, f.last_name
      HAVING COUNT(DISTINCT e.evaluation_id) >= 5) AS x
WHERE x.ranking <= 3
ORDER BY x.department_id, x.ranking;


-- ---------------------------------------------------------------------
-- Query 13. Do students who expect a higher grade give higher scores?
-- User: management, administrator
-- Tables: EVALUATION, QUESTION_RESPONSE
-- Method: GROUP BY expected_grade (and then attendance_level) with AVG and COUNT
-- ---------------------------------------------------------------------
SELECT e.expected_grade,
       COUNT(DISTINCT e.evaluation_id) AS evaluations,
       ROUND(AVG(r.score), 2)          AS average_score
FROM evaluation e
JOIN question_response r ON r.evaluation_id = e.evaluation_id
GROUP BY e.expected_grade
ORDER BY e.expected_grade;

SELECT e.attendance_level,
       COUNT(DISTINCT e.evaluation_id) AS evaluations,
       ROUND(AVG(r.score), 2)          AS average_score
FROM evaluation e
JOIN question_response r ON r.evaluation_id = e.evaluation_id
GROUP BY e.attendance_level
ORDER BY average_score DESC;


-- ---------------------------------------------------------------------
-- Query 14. Which faculty members work in more than one department?
-- User: administrator, management
-- Tables: FACULTY, FACULTY_DEPARTMENT, DEPARTMENT
-- Method: INNER JOIN + GROUP BY with HAVING COUNT(*) > 1. We also count
--         how many different schools (colleges) these departments belong to.
-- ---------------------------------------------------------------------
SELECT f.faculty_id,
       f.first_name || ' ' || f.last_name AS faculty_name,
       COUNT(*)                           AS departments,
       COUNT(DISTINCT d.school)           AS schools
FROM faculty f
JOIN faculty_department fd ON fd.faculty_id = f.faculty_id
JOIN department d          ON d.department_id = fd.department_id
GROUP BY f.faculty_id, f.first_name, f.last_name
HAVING COUNT(*) > 1
ORDER BY schools DESC, f.faculty_id;
