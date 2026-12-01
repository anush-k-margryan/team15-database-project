-- =====================================================================
-- Team #15 - Faculty Evaluation & Student Feedback Platform
-- Phase 4 - Functions, triggers, views, indexes and transaction
--           examples (PL/pgSQL)
-- Run after 01_DDL.sql and 02_DML.sql.
--
-- Some test statements below are WRONG ON PURPOSE (marked "EXPECTED ERROR").
-- They show that a trigger or a function stops bad data. Run the file
-- with psql WITHOUT ON_ERROR_STOP, so psql continues after these errors:
--     psql -d team15 -f 03_PLpgSQL.sql
-- Correct test examples are inside BEGIN ... ROLLBACK, so the data does
-- not change after the tests.
--
-- In the tests we use a fixed date '2026-12-01 12:00' as "now", because
-- our generated data uses this date as today (see generate_data.py).
-- =====================================================================


-- =====================================================================
-- PART 1. FUNCTIONS
-- =====================================================================

-- 1.1 fn_check_eligibility
-- Returns 'eligible' or the reason why the student cannot submit
-- an evaluation for this period (rules 1-4). Used by trigger 1 and
-- by fn_submit_evaluation.
CREATE OR REPLACE FUNCTION fn_check_eligibility(p_enrollment_id INT,
                                                p_period_id     INT,
                                                p_at            TIMESTAMP DEFAULT CURRENT_TIMESTAMP)
RETURNS TEXT
AS $$
DECLARE
    v_status       VARCHAR(10);
    v_enr_offering INT;
    v_per_offering INT;
    v_opens        TIMESTAMP;
    v_closes       TIMESTAMP;
BEGIN
    SELECT enrollment_status, offering_id
      INTO v_status, v_enr_offering
      FROM enrollment
     WHERE enrollment_id = p_enrollment_id;

    IF v_status IS NULL THEN
        RETURN 'enrollment does not exist';
    END IF;

    SELECT offering_id, opens_at, closes_at
      INTO v_per_offering, v_opens, v_closes
      FROM evaluation_period
     WHERE period_id = p_period_id;

    IF v_opens IS NULL THEN
        RETURN 'evaluation period does not exist';
    END IF;

    IF v_status <> 'enrolled' THEN
        RETURN 'student is not enrolled (status: ' || v_status || ')';
    END IF;

    IF v_enr_offering <> v_per_offering THEN
        RETURN 'enrollment and period are for different course offerings';
    END IF;

    IF p_at < v_opens OR p_at > v_closes THEN
        RETURN 'evaluation period is not open';
    END IF;

    IF EXISTS (SELECT 1 FROM evaluation
                WHERE enrollment_id = p_enrollment_id AND period_id = p_period_id) THEN
        RETURN 'evaluation is already submitted';
    END IF;

    RETURN 'eligible';
END;
$$ LANGUAGE plpgsql;


-- 1.2 fn_offering_avg_score
-- Average score of a course offering. Returns NULL if the offering has
-- fewer evaluations than min_responses of its period (rule 7, anonymity).
CREATE OR REPLACE FUNCTION fn_offering_avg_score(p_offering_id INT)
RETURNS NUMERIC
AS $$
DECLARE
    v_count INT;
    v_min   INT;
    v_avg   NUMERIC;
BEGIN
    SELECT COUNT(DISTINCT e.evaluation_id), MAX(p.min_responses), AVG(r.score)
      INTO v_count, v_min, v_avg
      FROM evaluation_period p
      JOIN evaluation e        ON e.period_id = p.period_id
      JOIN question_response r ON r.evaluation_id = e.evaluation_id
     WHERE p.offering_id = p_offering_id;

    IF v_count = 0 OR v_count < v_min THEN
        RETURN NULL;
    END IF;

    RETURN ROUND(v_avg, 2);
END;
$$ LANGUAGE plpgsql;


-- 1.3 fn_participation_rate
-- Percent of enrolled students who submitted an evaluation for the offering.
CREATE OR REPLACE FUNCTION fn_participation_rate(p_offering_id INT)
RETURNS NUMERIC
AS $$
DECLARE
    v_enrolled  INT;
    v_evaluated INT;
BEGIN
    SELECT COUNT(*) INTO v_enrolled
      FROM enrollment
     WHERE offering_id = p_offering_id AND enrollment_status = 'enrolled';

    IF v_enrolled = 0 THEN
        RETURN 0;
    END IF;

    SELECT COUNT(*) INTO v_evaluated
      FROM evaluation e
      JOIN enrollment en ON en.enrollment_id = e.enrollment_id
     WHERE en.offering_id = p_offering_id AND en.enrollment_status = 'enrolled';

    RETURN ROUND(100.0 * v_evaluated / v_enrolled, 1);
END;
$$ LANGUAGE plpgsql;


-- =====================================================================
-- PART 2. TRIGGERS
-- =====================================================================

-- Trigger 1: EVALUATION, before insert
-- Does not allow an evaluation if the student is not enrolled, the period
-- is not open, the offering is wrong, or it is already submitted.
CREATE OR REPLACE FUNCTION trg_evaluation_check()
RETURNS TRIGGER
AS $$
DECLARE
    v_result TEXT;
BEGIN
    v_result := fn_check_eligibility(NEW.enrollment_id, NEW.period_id, NEW.submitted_at);
    IF v_result <> 'eligible' THEN
        RAISE EXCEPTION 'Evaluation is not allowed: %', v_result;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER evaluation_check
    BEFORE INSERT ON evaluation
    FOR EACH ROW EXECUTE FUNCTION trg_evaluation_check();


-- Trigger 2: QUESTION_RESPONSE, before insert
-- The question must be in the form of the evaluation period, and the score
-- must be between scale_min and scale_max of the question (rule 5).
CREATE OR REPLACE FUNCTION trg_response_check()
RETURNS TRIGGER
AS $$
DECLARE
    v_period_form   INT;
    v_question_form INT;
    v_min           INT;
    v_max           INT;
BEGIN
    SELECT p.form_id INTO v_period_form
      FROM evaluation e
      JOIN evaluation_period p ON p.period_id = e.period_id
     WHERE e.evaluation_id = NEW.evaluation_id;

    SELECT form_id, scale_min, scale_max
      INTO v_question_form, v_min, v_max
      FROM evaluation_question
     WHERE question_id = NEW.question_id;

    IF v_question_form <> v_period_form THEN
        RAISE EXCEPTION 'Question % is not in the form of this evaluation period', NEW.question_id;
    END IF;

    IF NEW.score < v_min OR NEW.score > v_max THEN
        RAISE EXCEPTION 'Score % is out of range (% to %)', NEW.score, v_min, v_max;
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER response_check
    BEFORE INSERT ON question_response
    FOR EACH ROW EXECUTE FUNCTION trg_response_check();


-- Trigger 3: WRITTEN_FEEDBACK, before insert
-- Every new comment starts as 'pending' (rule 6), even if the insert
-- statement gives another status.
CREATE OR REPLACE FUNCTION trg_feedback_pending()
RETURNS TRIGGER
AS $$
BEGIN
    NEW.visibility_status := 'pending';
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER feedback_pending
    BEFORE INSERT ON written_feedback
    FOR EACH ROW EXECUTE FUNCTION trg_feedback_pending();


-- Trigger 4: FEEDBACK_REVIEW, after insert
-- After a review, the visibility of the comment becomes the decision of
-- the administrator. Old reviews stay as history.
CREATE OR REPLACE FUNCTION trg_review_apply()
RETURNS TRIGGER
AS $$
BEGIN
    UPDATE written_feedback
       SET visibility_status = NEW.decision
     WHERE feedback_id = NEW.feedback_id;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER review_apply
    AFTER INSERT ON feedback_review
    FOR EACH ROW EXECUTE FUNCTION trg_review_apply();


-- Trigger 5: FACULTY, before delete
-- A faculty member is never deleted, the status becomes 'inactive' (rule 8).
CREATE OR REPLACE FUNCTION trg_faculty_no_delete()
RETURNS TRIGGER
AS $$
BEGIN
    RAISE EXCEPTION 'Faculty members cannot be deleted. Use fn_deactivate_faculty(%) instead.', OLD.faculty_id;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER faculty_no_delete
    BEFORE DELETE ON faculty
    FOR EACH ROW EXECUTE FUNCTION trg_faculty_no_delete();


-- Trigger 6: STUDENT, FACULTY, ADMINISTRATOR, MANAGEMENT, before insert
-- The email must be unique in all four user tables without upper/lower case
-- (rule 9). Inside one table the unique index on lower(email) does this
-- (see 01_DDL.sql). This trigger checks all four tables before a new user
-- is added. (BEFORE INSERT: the new row is not in the table yet.)

-- Helper function: TRUE if the email already exists in one of the four
-- user tables (we compare in lower case). Triggers 6 and 8 use it.
CREATE OR REPLACE FUNCTION fn_email_exists(p_email VARCHAR)
RETURNS BOOLEAN
AS $$
BEGIN
    RETURN EXISTS (SELECT 1 FROM student       WHERE LOWER(email) = LOWER(p_email))
        OR EXISTS (SELECT 1 FROM faculty       WHERE LOWER(email) = LOWER(p_email))
        OR EXISTS (SELECT 1 FROM administrator WHERE LOWER(email) = LOWER(p_email))
        OR EXISTS (SELECT 1 FROM management    WHERE LOWER(email) = LOWER(p_email));
END;
$$ LANGUAGE plpgsql;

CREATE OR REPLACE FUNCTION trg_email_unique()
RETURNS TRIGGER
AS $$
BEGIN
    IF fn_email_exists(NEW.email) THEN
        RAISE EXCEPTION 'Email % is already used by another user', NEW.email;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER email_unique BEFORE INSERT ON student
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique();
CREATE TRIGGER email_unique BEFORE INSERT ON faculty
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique();
CREATE TRIGGER email_unique BEFORE INSERT ON administrator
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique();
CREATE TRIGGER email_unique BEFORE INSERT ON management
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique();


-- Trigger 7: QUESTION_RESPONSE, before update
-- The same checks as trigger 2, but when an answer is changed: the new
-- score must also be between scale_min and scale_max. It uses the same
-- trigger function as trigger 2.
CREATE TRIGGER response_check_update
    BEFORE UPDATE ON question_response
    FOR EACH ROW EXECUTE FUNCTION trg_response_check();


-- Trigger 8: STUDENT, FACULTY, ADMINISTRATOR, MANAGEMENT, before update
-- When a user changes the email, the new email must not exist in the
-- four user tables. If the email did not change (for example only the
-- name changed), there is nothing to check.
CREATE OR REPLACE FUNCTION trg_email_unique_update()
RETURNS TRIGGER
AS $$
BEGIN
    IF LOWER(NEW.email) <> LOWER(OLD.email) THEN
        IF fn_email_exists(NEW.email) THEN
            RAISE EXCEPTION 'Email % is already used by another user', NEW.email;
        END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER email_unique_update BEFORE UPDATE ON student
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique_update();
CREATE TRIGGER email_unique_update BEFORE UPDATE ON faculty
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique_update();
CREATE TRIGGER email_unique_update BEFORE UPDATE ON administrator
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique_update();
CREATE TRIGGER email_unique_update BEFORE UPDATE ON management
    FOR EACH ROW EXECUTE FUNCTION trg_email_unique_update();


-- =====================================================================
-- PART 3. FUNCTIONS THAT CHANGE DATA
-- These functions return nothing (RETURNS VOID). We run them with SELECT,
-- for example: SELECT fn_deactivate_faculty(1);
-- =====================================================================

-- 3.1 fn_submit_evaluation
-- Saves the evaluation, the answers and the optional comment together.
-- Every evaluation form has 3 questions (display_order 1, 2, 3), so the
-- function gets 3 scores: p_score1 is the answer to question 1, and so on.
-- One SELECT statement is one transaction: if any check or insert inside
-- the function fails, nothing is saved (no "half" evaluations).
CREATE OR REPLACE FUNCTION fn_submit_evaluation(p_enrollment_id    INT,
                                                p_period_id        INT,
                                                p_expected_grade   CHAR(1),
                                                p_attendance_level VARCHAR(10),
                                                p_weekly_hours     INT,
                                                p_score1           INT,
                                                p_score2           INT,
                                                p_score3           INT,
                                                p_comment          TEXT      DEFAULT NULL,
                                                p_submitted_at     TIMESTAMP DEFAULT CURRENT_TIMESTAMP)
RETURNS VOID
AS $$
DECLARE
    v_check   TEXT;
    v_form_id INT;
    v_eval_id INT;
    v_q1      INT;
    v_q2      INT;
    v_q3      INT;
BEGIN
    -- 1) Is the student allowed to submit?
    v_check := fn_check_eligibility(p_enrollment_id, p_period_id, p_submitted_at);
    IF v_check <> 'eligible' THEN
        RAISE EXCEPTION 'Cannot submit evaluation: %', v_check;
    END IF;

    -- 2) Completeness: all questions of the form must be answered
    IF p_score1 IS NULL OR p_score2 IS NULL OR p_score3 IS NULL THEN
        RAISE EXCEPTION 'All questions must be answered';
    END IF;

    -- 3) Find the form of the period and its 3 questions
    SELECT form_id INTO v_form_id FROM evaluation_period WHERE period_id = p_period_id;
    SELECT question_id INTO v_q1 FROM evaluation_question WHERE form_id = v_form_id AND display_order = 1;
    SELECT question_id INTO v_q2 FROM evaluation_question WHERE form_id = v_form_id AND display_order = 2;
    SELECT question_id INTO v_q3 FROM evaluation_question WHERE form_id = v_form_id AND display_order = 3;

    -- 4) Save the evaluation (trigger 1 checks it again)
    INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
    VALUES (p_enrollment_id, p_period_id, p_submitted_at, p_expected_grade, p_attendance_level, p_weekly_hours);

    -- the new evaluation (one enrollment has only one evaluation in one period)
    SELECT evaluation_id INTO v_eval_id
    FROM evaluation
    WHERE enrollment_id = p_enrollment_id AND period_id = p_period_id;

    -- 5) Save the 3 answers. Trigger 2 checks the score range, and
    --    UNIQUE(evaluation_id, question_id) stops two answers for one question.
    INSERT INTO question_response (evaluation_id, question_id, score) VALUES (v_eval_id, v_q1, p_score1);
    INSERT INTO question_response (evaluation_id, question_id, score) VALUES (v_eval_id, v_q2, p_score2);
    INSERT INTO question_response (evaluation_id, question_id, score) VALUES (v_eval_id, v_q3, p_score3);

    -- 6) Save the comment, if there is one (trigger 3 makes it 'pending')
    IF p_comment IS NOT NULL AND p_comment <> '' THEN
        INSERT INTO written_feedback (evaluation_id, comment_text, created_at)
        VALUES (v_eval_id, p_comment, p_submitted_at);
    END IF;

    RAISE NOTICE 'Evaluation % is saved', v_eval_id;
END;
$$ LANGUAGE plpgsql;


-- 3.2 fn_review_feedback
-- Saves the decision of an administrator. Trigger 4 then changes the
-- visibility of the comment.
CREATE OR REPLACE FUNCTION fn_review_feedback(p_feedback_id INT,
                                              p_admin_id    INT,
                                              p_decision    VARCHAR(10),
                                              p_reason_code VARCHAR(20),
                                              p_note        VARCHAR(255) DEFAULT NULL)
RETURNS VOID
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM administrator WHERE admin_id = p_admin_id AND is_active) THEN
        RAISE EXCEPTION 'Administrator % does not exist or is not active', p_admin_id;
    END IF;

    INSERT INTO feedback_review (feedback_id, admin_id, decision, reason_code, review_note, reviewed_at)
    VALUES (p_feedback_id, p_admin_id, p_decision, p_reason_code, p_note, CURRENT_TIMESTAMP);
END;
$$ LANGUAGE plpgsql;


-- 3.3 fn_deactivate_faculty
-- Makes a faculty member inactive. Nothing is deleted: department
-- connections, old offerings and evaluations stay.
CREATE OR REPLACE FUNCTION fn_deactivate_faculty(p_faculty_id INT)
RETURNS VOID
AS $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM faculty WHERE faculty_id = p_faculty_id) THEN
        RAISE EXCEPTION 'Faculty member % does not exist', p_faculty_id;
    END IF;

    UPDATE faculty SET status = 'inactive' WHERE faculty_id = p_faculty_id;
    RAISE NOTICE 'Faculty member % is now inactive', p_faculty_id;
END;
$$ LANGUAGE plpgsql;


-- =====================================================================
-- PART 4. VIEWS (no student columns, so evaluations stay anonymous)
-- =====================================================================

-- Results for faculty: only offerings with at least min_responses
-- evaluations are shown (rule 7).
CREATE VIEW v_faculty_results AS
SELECT o.offering_id,
       o.faculty_id,
       f.first_name || ' ' || f.last_name AS faculty_name,
       c.course_code,
       c.course_title,
       t.semester || ' ' || t.academic_year AS term,
       COUNT(DISTINCT e.evaluation_id)      AS number_of_evaluations,
       ROUND(AVG(r.score), 2)               AS average_score
FROM course_offering o
JOIN faculty f            ON f.faculty_id = o.faculty_id
JOIN course c             ON c.course_id = o.course_id
JOIN academic_term t      ON t.term_id = o.term_id
JOIN evaluation_period p  ON p.offering_id = o.offering_id
JOIN evaluation e         ON e.period_id = p.period_id
JOIN question_response r  ON r.evaluation_id = e.evaluation_id
GROUP BY o.offering_id, o.faculty_id, f.first_name, f.last_name, c.course_code, c.course_title,
         t.semester, t.academic_year, p.min_responses
HAVING COUNT(DISTINCT e.evaluation_id) >= p.min_responses;

-- Approved comments for faculty (without student or enrollment columns)
CREATE VIEW v_approved_comments AS
SELECT o.faculty_id,
       o.offering_id,
       w.comment_text,
       w.created_at
FROM written_feedback w
JOIN evaluation e        ON e.evaluation_id = w.evaluation_id
JOIN evaluation_period p ON p.period_id = e.period_id
JOIN course_offering o   ON o.offering_id = p.offering_id
WHERE w.visibility_status = 'approved';


-- =====================================================================
-- PART 5. INDEXES WITH EXPLAIN ANALYZE BEFORE AND AFTER
-- For every index we run the same query before and after creating it.
-- Compare the plan (Seq Scan -> Index Scan / Index Only Scan) and the
-- "Execution Time" at the end of the output.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Index 1: ENROLLMENT(offering_id)
-- Used by queries 6 and 11 and by fn_participation_rate: enrollments of
-- one offering. UNIQUE(student_id, offering_id) starts with student_id,
-- so it does not help here.
-- ---------------------------------------------------------------------
-- BEFORE
EXPLAIN ANALYZE
SELECT COUNT(*) FROM enrollment
WHERE offering_id = 995 AND enrollment_status = 'enrolled';

CREATE INDEX idx_enrollment_offering ON enrollment (offering_id);

-- AFTER
EXPLAIN ANALYZE
SELECT COUNT(*) FROM enrollment
WHERE offering_id = 995 AND enrollment_status = 'enrolled';


-- ---------------------------------------------------------------------
-- Index 2: EVALUATION(period_id)
-- Reports by evaluation period (queries 3, 4, 5, 7, 10, 12).
-- UNIQUE(enrollment_id, period_id) starts with enrollment_id, so it does
-- not help much when we search by period: in the BEFORE plan PostgreSQL
-- reads the WHOLE unique index (high cost), in the AFTER plan it goes
-- directly to the rows of one period.
-- ---------------------------------------------------------------------
-- BEFORE
EXPLAIN ANALYZE
SELECT COUNT(*) FROM evaluation WHERE period_id = 600;

CREATE INDEX idx_evaluation_period ON evaluation (period_id);

-- AFTER
EXPLAIN ANALYZE
SELECT COUNT(*) FROM evaluation WHERE period_id = 600;


-- ---------------------------------------------------------------------
-- Index 3: COURSE_OFFERING(faculty_id)
-- Query 5, query 8 and the view v_faculty_results look for the course
-- offerings of a faculty member. PostgreSQL does not create indexes on
-- foreign key columns automatically, so without this index it reads the
-- whole COURSE_OFFERING table every time.
-- ---------------------------------------------------------------------
-- BEFORE
EXPLAIN ANALYZE
SELECT offering_id, section FROM course_offering WHERE faculty_id = 95;

CREATE INDEX idx_offering_faculty ON course_offering (faculty_id);

-- AFTER
EXPLAIN ANALYZE
SELECT offering_id, section FROM course_offering WHERE faculty_id = 95;


-- ---------------------------------------------------------------------
-- Index 4: partial index WRITTEN_FEEDBACK(created_at) WHERE pending
-- The moderation list (query 9) takes pending comments, oldest first.
-- Only about 2% of comments are pending, so the index is very small
-- (16 kB, the table is 168 kB). Without the index PostgreSQL reads the
-- whole table (Seq Scan); with the index it reads only the pending rows.
-- ---------------------------------------------------------------------
-- BEFORE
EXPLAIN ANALYZE
SELECT feedback_id, created_at, comment_text
FROM written_feedback
WHERE visibility_status = 'pending'
ORDER BY created_at
LIMIT 20;

CREATE INDEX idx_feedback_pending ON written_feedback (created_at)
    WHERE visibility_status = 'pending';

-- AFTER
EXPLAIN ANALYZE
SELECT feedback_id, created_at, comment_text
FROM written_feedback
WHERE visibility_status = 'pending'
ORDER BY created_at
LIMIT 20;


-- =====================================================================
-- PART 6. TESTS: FUNCTIONS
-- Test data (generated with seed 15):
--   enrollment 598 - enrolled in offering 78 (Fall 2026), not evaluated yet
--   enrollment 603 - dropped from offering 78
--   period 78      - period of offering 78, open until 2026-12-11 23:59, form 988
--   enrollment 2 / period 1 - Fall 2022, the period is closed
-- =====================================================================
SELECT fn_check_eligibility(598, 78, '2026-12-01 12:00') AS correct_case;      -- eligible
SELECT fn_check_eligibility(603, 78, '2026-12-01 12:00') AS dropped_student;   -- not enrolled
SELECT fn_check_eligibility(2,   1,  '2026-12-01 12:00') AS closed_period;     -- not open
SELECT fn_check_eligibility(598, 1,  '2026-12-01 12:00') AS wrong_offering;    -- different offerings

SELECT offering_id,
       fn_offering_avg_score(offering_id) AS average_score,
       fn_participation_rate(offering_id) AS participation_percent
FROM course_offering
WHERE offering_id BETWEEN 1 AND 10
ORDER BY offering_id;


-- =====================================================================
-- PART 7. TESTS: TRIGGERS (correct and wrong examples for each)
-- =====================================================================

-- Trigger 1 (EVALUATION, before insert) ---------------------------------
-- correct: enrolled student, open period
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'B', '>90%', 5);
SELECT evaluation_id, enrollment_id, period_id FROM evaluation WHERE enrollment_id = 598;
ROLLBACK;
-- wrong: dropped student -> EXPECTED ERROR
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (603, 78, '2026-12-01 12:00', 'B', '>90%', 5);


-- Trigger 2 (QUESTION_RESPONSE, before insert or update) -----------------
-- form 988 has questions 2962 - 2964 (scale 1 to 5)
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
-- correct: question of the right form, score 4
INSERT INTO question_response (evaluation_id, question_id, score)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 2962, 4);
SELECT * FROM question_response WHERE evaluation_id = (SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598);
ROLLBACK;

BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
-- wrong: question 1 belongs to form 1, not to form 988 -> EXPECTED ERROR
INSERT INTO question_response (evaluation_id, question_id, score)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 1, 4);
ROLLBACK;

BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
-- wrong: score 7 is out of the range 1..5 -> EXPECTED ERROR
INSERT INTO question_response (evaluation_id, question_id, score)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 2962, 7);
ROLLBACK;


-- Trigger 3 (WRITTEN_FEEDBACK, before insert) ----------------------------
-- The insert asks for 'approved', but the trigger saves 'pending'.
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
INSERT INTO written_feedback (evaluation_id, comment_text, visibility_status)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 'Very good course.', 'approved');
SELECT feedback_id, comment_text, visibility_status       -- shows 'pending'
FROM written_feedback
WHERE evaluation_id = (SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598);
ROLLBACK;
-- wrong: empty comment -> EXPECTED ERROR (CHECK constraint)
INSERT INTO written_feedback (evaluation_id, comment_text) VALUES (1, '');


-- Trigger 4 (FEEDBACK_REVIEW, after insert) ------------------------------
-- correct: comment 454 is pending; after the review it becomes 'approved'
BEGIN;
SELECT feedback_id, visibility_status FROM written_feedback WHERE feedback_id = 454;
SELECT fn_review_feedback(454, 1, 'approved', 'ok');
SELECT feedback_id, visibility_status FROM written_feedback WHERE feedback_id = 454;
ROLLBACK;
-- wrong: rejected without a real reason -> EXPECTED ERROR (CHECK), status stays 'pending'
SELECT fn_review_feedback(454, 1, 'rejected', 'ok');


-- Trigger 5 (FACULTY, before delete) -------------------------------------
-- correct way: deactivate (nothing is deleted)
BEGIN;
SELECT fn_deactivate_faculty(1);
SELECT faculty_id, status FROM faculty WHERE faculty_id = 1;
ROLLBACK;
-- wrong: delete -> EXPECTED ERROR
DELETE FROM faculty WHERE faculty_id = 1;


-- Trigger 6 (email unique in all user tables) ----------------------------
-- correct: a new, unused email
BEGIN;
INSERT INTO faculty (email, first_name, last_name, academic_rank, employment_type, hire_date)
VALUES ('new.lecturer@fictional-uni.edu', 'New', 'Lecturer', 'Lecturer', 'part-time', '2026-09-01');
SELECT faculty_id, email FROM faculty WHERE email = 'new.lecturer@fictional-uni.edu';
ROLLBACK;
-- wrong: student 1 already has sona_nersisyan@student.fictional-uni.edu (here in upper case) -> EXPECTED ERROR
INSERT INTO faculty (email, first_name, last_name, academic_rank, employment_type, hire_date)
VALUES ('SONA_NERSISYAN@student.fictional-uni.edu', 'Sona', 'Nersisyan', 'Lecturer', 'part-time', '2026-09-01');
-- wrong: same email in the same table with different letter case -> EXPECTED ERROR
-- (the trigger stops it first; the unique index on lower(email) would also stop it)
INSERT INTO student (email, first_name, last_name, degree_program, admission_year)
VALUES ('Sona_Nersisyan@STUDENT.fictional-uni.edu', 'Sona', 'Nersisyan', 'BS in Computer Science', 2026);


-- Trigger 7 (QUESTION_RESPONSE, before update) -------------------------
-- correct: change an answer to another score inside the range
BEGIN;
UPDATE question_response SET score = 4 WHERE response_id = 1;
SELECT response_id, score FROM question_response WHERE response_id = 1;
ROLLBACK;
-- wrong: change an answer to 9 (out of the range 1..5) -> EXPECTED ERROR
UPDATE question_response SET score = 9 WHERE response_id = 1;


-- Trigger 8 (email unique, before update) --------------------------------
-- correct: change only the name (the email is not checked)
BEGIN;
UPDATE faculty SET last_name = 'Petrosyan' WHERE faculty_id = 1;
SELECT faculty_id, last_name, email FROM faculty WHERE faculty_id = 1;
ROLLBACK;
-- correct: change the email to a new, unused email
BEGIN;
UPDATE faculty SET email = 'new.email@fictional-uni.edu' WHERE faculty_id = 1;
SELECT faculty_id, email FROM faculty WHERE faculty_id = 1;
ROLLBACK;
-- wrong: change the email to the email of student 1 -> EXPECTED ERROR
UPDATE faculty SET email = 'SONA_NERSISYAN@student.fictional-uni.edu' WHERE faculty_id = 1;


-- =====================================================================
-- PART 8. TESTS: DATA-CHANGING FUNCTIONS AND TRANSACTIONS
-- =====================================================================

-- 8.1 fn_submit_evaluation - correct: all 3 questions of form 988 + comment
BEGIN;
SELECT fn_submit_evaluation(598, 78, 'A', '>90%', 6, 5, 4, 5,
                            'Clear explanations and useful homework.', '2026-12-01 12:00');
SELECT e.evaluation_id, COUNT(r.response_id) AS answers, w.visibility_status AS comment_status
FROM evaluation e
JOIN question_response r     ON r.evaluation_id = e.evaluation_id
LEFT JOIN written_feedback w ON w.evaluation_id = e.evaluation_id
WHERE e.enrollment_id = 598
GROUP BY e.evaluation_id, w.visibility_status;
ROLLBACK;

-- 8.2 fn_submit_evaluation - wrong: the third answer is missing (NULL) -> EXPECTED ERROR
SELECT fn_submit_evaluation(598, 78, 'A', '>90%', 6, 5, 4, NULL, NULL, '2026-12-01 12:00');

-- 8.3 fn_submit_evaluation - wrong: the third score is 9 (out of range 1..5).
-- The evaluation row and the first 2 answers are inserted first, then the
-- 3rd answer fails. Because one SELECT is one transaction, the evaluation and
-- the first 2 answers are also cancelled -> EXPECTED ERROR
SELECT fn_submit_evaluation(598, 78, 'A', '>90%', 6, 5, 4, 9, NULL, '2026-12-01 12:00');
-- Nothing was saved: the result is 0
SELECT COUNT(*) AS saved_evaluations FROM evaluation WHERE enrollment_id = 598;

-- 8.4 A simple transaction with ROLLBACK
SELECT offering_id, capacity FROM course_offering WHERE offering_id = 78;     -- before
BEGIN;
UPDATE course_offering SET capacity = capacity + 10 WHERE offering_id = 78;
SELECT offering_id, capacity FROM course_offering WHERE offering_id = 78;     -- changed inside the transaction
ROLLBACK;
SELECT offering_id, capacity FROM course_offering WHERE offering_id = 78;     -- the same as before

-- 8.5 A transaction with COMMIT: two changes saved together.
-- An administrator moves a student from offering 78 to another section:
-- the old enrollment becomes 'dropped' and a new enrollment is added.
-- Both changes are saved together or not at all.
-- (We undo it at the end, so the script can be run again.)
SELECT enrollment_id, offering_id, enrollment_status FROM enrollment WHERE enrollment_id = 600;
BEGIN;
UPDATE enrollment
   SET enrollment_status = 'dropped', status_changed_at = '2026-12-01 12:00'
 WHERE enrollment_id = 600;
-- (enrollment 600 belongs to student 439)
INSERT INTO enrollment (student_id, offering_id, enrollment_status, enrolled_at)
VALUES (439, 13, 'enrolled', '2026-12-01 12:00');
COMMIT;
SELECT e.enrollment_id, e.offering_id, e.enrollment_status
FROM enrollment e
WHERE e.student_id = (SELECT student_id FROM enrollment WHERE enrollment_id = 600)
  AND e.offering_id IN (78, 13);
-- undo the demo
BEGIN;
DELETE FROM enrollment
 WHERE offering_id = 13
   AND student_id = (SELECT student_id FROM enrollment WHERE enrollment_id = 600)
   AND enrolled_at = '2026-12-01 12:00';
UPDATE enrollment SET enrollment_status = 'enrolled', status_changed_at = NULL WHERE enrollment_id = 600;
COMMIT;
