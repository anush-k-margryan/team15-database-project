-- Team #15 - Faculty Evaluation & Student Feedback Platform
-- Phase 4 - reports (queries 1-14 from the queries specification)
-- run after 01, 02 and 03 (query 10 uses fn_offering_avg_score from 03)
-- we use '2026-12-01 12:00' as today, the same date as in our data


-- Q1: evaluations that student 222 can still submit
-- not exists = skip the ones already submitted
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


-- Q2: courses in Fall 2026 and who teaches them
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


-- Q3: closed periods where nobody answered
-- left join so the periods with no evaluations stay (evaluation_id is null)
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


-- Q4: departments with less than 50 evaluations
-- right join so departments with 0 evaluations are also shown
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


-- Q5: faculty with average higher than their primary department
-- correlated subquery: fd.department_id comes from the outer query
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


-- Q6: offerings with participation lower than the average (lowest 20)
-- x = participation of each offering, the second subquery = the average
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


-- Q7: questions with lower score than the term average (Spring 2026)
-- grouped by question text, because the same question is in many forms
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


-- Q8: approved comments of faculty 95
-- no student columns here, so the comments stay anonymous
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


-- Q9: pending comments for moderation, oldest first (first 20)
-- left join: comments without any review yet
SELECT w.feedback_id,
       w.created_at,
       w.comment_text
FROM written_feedback w
LEFT JOIN feedback_review fr ON fr.feedback_id = w.feedback_id
WHERE w.visibility_status = 'pending'
  AND fr.review_id IS NULL
ORDER BY w.created_at
LIMIT 20;


-- Q10: how course DS002-114 changes from one term to the next
-- self join: o1 = offering in one term, o2 = same course in the next term
-- the average is null if there are too few evaluations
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


-- Q11: students of department 39 who did not evaluate yet and the
-- period closes in the next 2 days (for the reminder emails)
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


-- Q12: top 3 faculty in each department in Spring 2026
-- rank() inside the subquery, then we keep ranking <= 3
-- only faculty with at least 5 evaluations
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


-- Q13: average score by expected grade
SELECT e.expected_grade,
       COUNT(DISTINCT e.evaluation_id) AS evaluations,
       ROUND(AVG(r.score), 2)          AS average_score
FROM evaluation e
JOIN question_response r ON r.evaluation_id = e.evaluation_id
GROUP BY e.expected_grade
ORDER BY e.expected_grade;

-- and by attendance
SELECT e.attendance_level,
       COUNT(DISTINCT e.evaluation_id) AS evaluations,
       ROUND(AVG(r.score), 2)          AS average_score
FROM evaluation e
JOIN question_response r ON r.evaluation_id = e.evaluation_id
GROUP BY e.attendance_level
ORDER BY average_score DESC;


-- Q14: faculty who work in more than one department
-- schools = in how many different schools these departments are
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