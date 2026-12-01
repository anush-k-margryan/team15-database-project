-- Team #15 - Faculty Evaluation & Student Feedback Platform
-- Phase 4 - functions, triggers, views, indexes, transactions
-- run after 01 and 02, without ON_ERROR_STOP
-- lines marked EXPECTED ERROR are wrong on purpose (to show the checks work)
-- '2026-12-01 12:00' is used as today in the tests


-- ========== part 1: functions ==========

-- returns 'eligible' or why the student can't evaluate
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


-- average score of an offering, null if there are not enough evaluations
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


-- % of enrolled students who evaluated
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


-- ========== part 2: triggers ==========

-- trigger 1 (evaluation, before insert): student must be eligible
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


-- trigger 2 (question_response, before insert): question from the right form, score in range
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


-- trigger 3 (written_feedback, before insert): new comment is always pending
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


-- trigger 4 (feedback_review, after insert): comment gets the decision of the review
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


-- trigger 5 (faculty, before delete): we never delete faculty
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


-- helper: true if the email is already in one of the 4 user tables (lower case)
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

-- trigger 6 (4 user tables, before insert): email must not exist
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


-- trigger 7 (question_response, before update): same check as trigger 2
CREATE TRIGGER response_check_update
    BEFORE UPDATE ON question_response
    FOR EACH ROW EXECUTE FUNCTION trg_response_check();


-- trigger 8 (4 user tables, before update): new email must not exist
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


-- ========== part 3: functions that change data ==========

-- saves evaluation + 3 answers + comment together, if one fails nothing is saved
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
    v_check := fn_check_eligibility(p_enrollment_id, p_period_id, p_submitted_at);
    IF v_check <> 'eligible' THEN
        RAISE EXCEPTION 'Cannot submit evaluation: %', v_check;
    END IF;

    IF p_score1 IS NULL OR p_score2 IS NULL OR p_score3 IS NULL THEN
        RAISE EXCEPTION 'All questions must be answered';
    END IF;

    SELECT form_id INTO v_form_id FROM evaluation_period WHERE period_id = p_period_id;
    SELECT question_id INTO v_q1 FROM evaluation_question WHERE form_id = v_form_id AND display_order = 1;
    SELECT question_id INTO v_q2 FROM evaluation_question WHERE form_id = v_form_id AND display_order = 2;
    SELECT question_id INTO v_q3 FROM evaluation_question WHERE form_id = v_form_id AND display_order = 3;

    INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
    VALUES (p_enrollment_id, p_period_id, p_submitted_at, p_expected_grade, p_attendance_level, p_weekly_hours);

    SELECT evaluation_id INTO v_eval_id
    FROM evaluation
    WHERE enrollment_id = p_enrollment_id AND period_id = p_period_id;

    INSERT INTO question_response (evaluation_id, question_id, score) VALUES (v_eval_id, v_q1, p_score1);
    INSERT INTO question_response (evaluation_id, question_id, score) VALUES (v_eval_id, v_q2, p_score2);
    INSERT INTO question_response (evaluation_id, question_id, score) VALUES (v_eval_id, v_q3, p_score3);

    IF p_comment IS NOT NULL AND p_comment <> '' THEN
        INSERT INTO written_feedback (evaluation_id, comment_text, created_at)
        VALUES (v_eval_id, p_comment, p_submitted_at);
    END IF;

    RAISE NOTICE 'Evaluation % is saved', v_eval_id;
END;
$$ LANGUAGE plpgsql;


-- saves the review of an admin (then trigger 4 updates the comment)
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


-- makes faculty inactive, nothing is deleted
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


-- ========== part 4: views (no student columns) ==========

-- results for faculty, only if there are enough evaluations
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

-- approved comments for faculty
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


-- ========== part 5: indexes, explain analyze before and after ==========

-- index 1: enrollment(offering_id) for q6, q11 (the unique index starts with student_id)
EXPLAIN ANALYZE
SELECT COUNT(*) FROM enrollment
WHERE offering_id = 995 AND enrollment_status = 'enrolled';

CREATE INDEX idx_enrollment_offering ON enrollment (offering_id);

EXPLAIN ANALYZE
SELECT COUNT(*) FROM enrollment
WHERE offering_id = 995 AND enrollment_status = 'enrolled';


-- index 2: evaluation(period_id) for q3, q4, q5, q7, q10, q12
EXPLAIN ANALYZE
SELECT COUNT(*) FROM evaluation WHERE period_id = 600;

CREATE INDEX idx_evaluation_period ON evaluation (period_id);

EXPLAIN ANALYZE
SELECT COUNT(*) FROM evaluation WHERE period_id = 600;


-- index 3: course_offering(faculty_id) for q5, q8 and v_faculty_results
EXPLAIN ANALYZE
SELECT offering_id, section FROM course_offering WHERE faculty_id = 95;

CREATE INDEX idx_offering_faculty ON course_offering (faculty_id);

EXPLAIN ANALYZE
SELECT offering_id, section FROM course_offering WHERE faculty_id = 95;


-- index 4: partial index, only pending comments (q9, moderation list)
EXPLAIN ANALYZE
SELECT feedback_id, created_at, comment_text
FROM written_feedback
WHERE visibility_status = 'pending'
ORDER BY created_at
LIMIT 20;

CREATE INDEX idx_feedback_pending ON written_feedback (created_at)
    WHERE visibility_status = 'pending';

EXPLAIN ANALYZE
SELECT feedback_id, created_at, comment_text
FROM written_feedback
WHERE visibility_status = 'pending'
ORDER BY created_at
LIMIT 20;


-- ========== part 6: tests for functions ==========
-- 598 = enrolled in offering 78, 603 = dropped, period 78 is open (form 988)

SELECT fn_check_eligibility(598, 78, '2026-12-01 12:00') AS correct_case;
SELECT fn_check_eligibility(603, 78, '2026-12-01 12:00') AS dropped_student;
SELECT fn_check_eligibility(2,   1,  '2026-12-01 12:00') AS closed_period;
SELECT fn_check_eligibility(598, 1,  '2026-12-01 12:00') AS wrong_offering;

SELECT offering_id,
       fn_offering_avg_score(offering_id) AS average_score,
       fn_participation_rate(offering_id) AS participation_percent
FROM course_offering
WHERE offering_id BETWEEN 1 AND 10
ORDER BY offering_id;


-- ========== part 7: tests for triggers ==========

-- trigger 1 ok
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'B', '>90%', 5);
SELECT evaluation_id, enrollment_id, period_id FROM evaluation WHERE enrollment_id = 598;
ROLLBACK;
-- trigger 1, dropped student -> EXPECTED ERROR
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (603, 78, '2026-12-01 12:00', 'B', '>90%', 5);


-- trigger 2 ok
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
INSERT INTO question_response (evaluation_id, question_id, score)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 2962, 4);
SELECT * FROM question_response WHERE evaluation_id = (SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598);
ROLLBACK;

-- trigger 2, question from another form -> EXPECTED ERROR
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
INSERT INTO question_response (evaluation_id, question_id, score)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 1, 4);
ROLLBACK;

-- trigger 2, score 7 -> EXPECTED ERROR
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
INSERT INTO question_response (evaluation_id, question_id, score)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 2962, 7);
ROLLBACK;


-- trigger 3: we insert 'approved' but it saves 'pending'
BEGIN;
INSERT INTO evaluation (enrollment_id, period_id, submitted_at, expected_grade, attendance_level, weekly_hours)
VALUES (598, 78, '2026-12-01 12:00', 'A', '>90%', 6);
INSERT INTO written_feedback (evaluation_id, comment_text, visibility_status)
VALUES ((SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598), 'Very good course.', 'approved');
SELECT feedback_id, comment_text, visibility_status
FROM written_feedback
WHERE evaluation_id = (SELECT evaluation_id FROM evaluation WHERE enrollment_id = 598);
ROLLBACK;
-- empty comment -> EXPECTED ERROR
INSERT INTO written_feedback (evaluation_id, comment_text) VALUES (1, '');


-- trigger 4 ok, pending comment 454 becomes approved
BEGIN;
SELECT feedback_id, visibility_status FROM written_feedback WHERE feedback_id = 454;
SELECT fn_review_feedback(454, 1, 'approved', 'ok');
SELECT feedback_id, visibility_status FROM written_feedback WHERE feedback_id = 454;
ROLLBACK;
-- rejected but reason is ok -> EXPECTED ERROR
SELECT fn_review_feedback(454, 1, 'rejected', 'ok');


-- trigger 5: the right way is to deactivate
BEGIN;
SELECT fn_deactivate_faculty(1);
SELECT faculty_id, status FROM faculty WHERE faculty_id = 1;
ROLLBACK;
-- delete -> EXPECTED ERROR
DELETE FROM faculty WHERE faculty_id = 1;


-- trigger 6 ok, new email
BEGIN;
INSERT INTO faculty (email, first_name, last_name, academic_rank, employment_type, hire_date)
VALUES ('new.lecturer@fictional-uni.edu', 'New', 'Lecturer', 'Lecturer', 'part-time', '2026-09-01');
SELECT faculty_id, email FROM faculty WHERE email = 'new.lecturer@fictional-uni.edu';
ROLLBACK;
-- email of student 1 (upper case) -> EXPECTED ERROR
INSERT INTO faculty (email, first_name, last_name, academic_rank, employment_type, hire_date)
VALUES ('SONA_NERSISYAN@student.fictional-uni.edu', 'Sona', 'Nersisyan', 'Lecturer', 'part-time', '2026-09-01');
-- same email in the same table -> EXPECTED ERROR
INSERT INTO student (email, first_name, last_name, degree_program, admission_year)
VALUES ('Sona_Nersisyan@STUDENT.fictional-uni.edu', 'Sona', 'Nersisyan', 'BS in Computer Science', 2026);


-- trigger 7 ok
BEGIN;
UPDATE question_response SET score = 4 WHERE response_id = 1;
SELECT response_id, score FROM question_response WHERE response_id = 1;
ROLLBACK;
-- score 9 -> EXPECTED ERROR
UPDATE question_response SET score = 9 WHERE response_id = 1;


-- trigger 8 ok, only the name changes
BEGIN;
UPDATE faculty SET last_name = 'Petrosyan' WHERE faculty_id = 1;
SELECT faculty_id, last_name, email FROM faculty WHERE faculty_id = 1;
ROLLBACK;
-- trigger 8 ok, new email
BEGIN;
UPDATE faculty SET email = 'new.email@fictional-uni.edu' WHERE faculty_id = 1;
SELECT faculty_id, email FROM faculty WHERE faculty_id = 1;
ROLLBACK;
-- email of student 1 -> EXPECTED ERROR
UPDATE faculty SET email = 'SONA_NERSISYAN@student.fictional-uni.edu' WHERE faculty_id = 1;


-- ========== part 8: tests for functions that change data, transactions ==========

-- submit evaluation ok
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

-- one answer missing -> EXPECTED ERROR
SELECT fn_submit_evaluation(598, 78, 'A', '>90%', 6, 5, 4, NULL, NULL, '2026-12-01 12:00');

-- third score is 9 -> EXPECTED ERROR, and nothing is saved (count = 0)
SELECT fn_submit_evaluation(598, 78, 'A', '>90%', 6, 5, 4, 9, NULL, '2026-12-01 12:00');
SELECT COUNT(*) AS saved_evaluations FROM evaluation WHERE enrollment_id = 598;

-- rollback: capacity is the same as before
SELECT offering_id, capacity FROM course_offering WHERE offering_id = 78;
BEGIN;
UPDATE course_offering SET capacity = capacity + 10 WHERE offering_id = 78;
SELECT offering_id, capacity FROM course_offering WHERE offering_id = 78;
ROLLBACK;
SELECT offering_id, capacity FROM course_offering WHERE offering_id = 78;

-- commit: move student 439 from offering 78 to 13, both changes together
SELECT enrollment_id, offering_id, enrollment_status FROM enrollment WHERE enrollment_id = 600;
BEGIN;
UPDATE enrollment
   SET enrollment_status = 'dropped', status_changed_at = '2026-12-01 12:00'
 WHERE enrollment_id = 600;
INSERT INTO enrollment (student_id, offering_id, enrollment_status, enrolled_at)
VALUES (439, 13, 'enrolled', '2026-12-01 12:00');
COMMIT;
SELECT e.enrollment_id, e.offering_id, e.enrollment_status
FROM enrollment e
WHERE e.student_id = (SELECT student_id FROM enrollment WHERE enrollment_id = 600)
  AND e.offering_id IN (78, 13);
-- undo it
BEGIN;
DELETE FROM enrollment
 WHERE offering_id = 13
   AND student_id = (SELECT student_id FROM enrollment WHERE enrollment_id = 600)
   AND enrolled_at = '2026-12-01 12:00';
UPDATE enrollment SET enrollment_status = 'enrolled', status_changed_at = NULL WHERE enrollment_id = 600;
COMMIT;