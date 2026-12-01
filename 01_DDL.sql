-- =====================================================================
-- Team #15 - Faculty Evaluation & Student Feedback Platform
-- Phase 4 - DDL script: creates the full database schema
-- Database: PostgreSQL
-- Run order: 01_DDL.sql -> 02_DML.sql -> 03_PLpgSQL.sql -> 04_Reports.sql
-- =====================================================================

-- Drop old tables (children first), so the script can be run again
DROP TABLE IF EXISTS feedback_review     CASCADE;
DROP TABLE IF EXISTS written_feedback    CASCADE;
DROP TABLE IF EXISTS question_response   CASCADE;
DROP TABLE IF EXISTS evaluation          CASCADE;
DROP TABLE IF EXISTS evaluation_period   CASCADE;
DROP TABLE IF EXISTS evaluation_question CASCADE;
DROP TABLE IF EXISTS evaluation_form     CASCADE;
DROP TABLE IF EXISTS enrollment          CASCADE;
DROP TABLE IF EXISTS course_offering     CASCADE;
DROP TABLE IF EXISTS academic_term       CASCADE;
DROP TABLE IF EXISTS course              CASCADE;
DROP TABLE IF EXISTS faculty_department  CASCADE;
DROP TABLE IF EXISTS student             CASCADE;
DROP TABLE IF EXISTS faculty             CASCADE;
DROP TABLE IF EXISTS department          CASCADE;
DROP TABLE IF EXISTS administrator       CASCADE;
DROP TABLE IF EXISTS management          CASCADE;


-- ---------------------------------------------------------------------
-- People: the four user tables
-- All emails are fictional university emails (domain fictional-uni.edu,
-- students: student.fictional-uni.edu). We do not use real emails.
-- Every email is unique without upper/lower case
-- (rule 9). Inside one table this is done with a unique index on
-- lower(email). Between the tables it is checked by trigger 6
-- (see 03_PLpgSQL.sql).
-- ---------------------------------------------------------------------
CREATE TABLE management (
    manager_id      SERIAL       PRIMARY KEY,
    email           VARCHAR(100) NOT NULL CHECK (email LIKE '%fictional-uni.edu'),
    first_name      VARCHAR(50)  NOT NULL,
    last_name       VARCHAR(50)  NOT NULL,
    position_title  VARCHAR(60)  NOT NULL,
    appointed_on    DATE         NOT NULL
);
CREATE UNIQUE INDEX uq_management_email ON management (LOWER(email));

CREATE TABLE administrator (
    admin_id        SERIAL       PRIMARY KEY,
    email           VARCHAR(100) NOT NULL CHECK (email LIKE '%fictional-uni.edu'),
    first_name      VARCHAR(50)  NOT NULL,
    last_name       VARCHAR(50)  NOT NULL,
    office          VARCHAR(60)  NOT NULL,
    is_active       BOOLEAN      NOT NULL DEFAULT TRUE
);
CREATE UNIQUE INDEX uq_administrator_email ON administrator (LOWER(email));

CREATE TABLE faculty (
    faculty_id      SERIAL       PRIMARY KEY,
    email           VARCHAR(100) NOT NULL CHECK (email LIKE '%fictional-uni.edu'),
    first_name      VARCHAR(50)  NOT NULL,
    last_name       VARCHAR(50)  NOT NULL,
    academic_rank   VARCHAR(30)  NOT NULL
        CHECK (academic_rank IN ('Lecturer', 'Senior Lecturer', 'Assistant Professor',
                                 'Associate Professor', 'Professor')),
    employment_type VARCHAR(20)  NOT NULL
        CHECK (employment_type IN ('full-time', 'part-time', 'visiting')),
    hire_date       DATE         NOT NULL,
    status          VARCHAR(10)  NOT NULL DEFAULT 'active'
        CHECK (status IN ('active', 'inactive'))
);
CREATE UNIQUE INDEX uq_faculty_email ON faculty (LOWER(email));

CREATE TABLE student (
    student_id      SERIAL       PRIMARY KEY,
    email           VARCHAR(100) NOT NULL CHECK (email LIKE '%fictional-uni.edu'),
    first_name      VARCHAR(50)  NOT NULL,
    last_name       VARCHAR(50)  NOT NULL,
    degree_program  VARCHAR(80)  NOT NULL,
    admission_year  INT          NOT NULL CHECK (admission_year BETWEEN 1991 AND 2030),
    status          VARCHAR(10)  NOT NULL DEFAULT 'active'
        CHECK (status IN ('active', 'graduated', 'inactive'))
);
CREATE UNIQUE INDEX uq_student_email ON student (LOWER(email));


-- ---------------------------------------------------------------------
-- Departments and courses
-- ---------------------------------------------------------------------
CREATE TABLE department (
    department_id   SERIAL       PRIMARY KEY,
    manager_id      INT          NOT NULL REFERENCES management (manager_id),
    dept_code       VARCHAR(10)  NOT NULL UNIQUE,
    name            VARCHAR(100) NOT NULL,
    school          VARCHAR(100) NOT NULL,
    office_email    VARCHAR(100) NOT NULL CHECK (office_email LIKE '%fictional-uni.edu')
);

-- Many-to-many: a faculty member can work in many departments
CREATE TABLE faculty_department (
    faculty_id       INT         NOT NULL REFERENCES faculty (faculty_id),
    department_id    INT         NOT NULL REFERENCES department (department_id),
    appointment_type VARCHAR(10) NOT NULL CHECK (appointment_type IN ('primary', 'joint')),
    start_date       DATE        NOT NULL,
    PRIMARY KEY (faculty_id, department_id)
);
-- Rule 10: only one primary department for one faculty member
CREATE UNIQUE INDEX uq_faculty_primary_department
    ON faculty_department (faculty_id)
    WHERE appointment_type = 'primary';

CREATE TABLE course (
    course_id       SERIAL       PRIMARY KEY,
    department_id   INT          NOT NULL REFERENCES department (department_id),
    course_code     VARCHAR(12)  NOT NULL UNIQUE,
    course_title    VARCHAR(120) NOT NULL,
    credits         INT          NOT NULL CHECK (credits BETWEEN 1 AND 6),
    level           VARCHAR(15)  NOT NULL CHECK (level IN ('undergraduate', 'graduate')),
    description     TEXT
);

-- Rule 11: one semester of one academic year, cannot repeat
CREATE TABLE academic_term (
    term_id         SERIAL       PRIMARY KEY,
    semester        VARCHAR(6)   NOT NULL CHECK (semester IN ('Fall', 'Spring', 'Summer')),
    academic_year   INT          NOT NULL,
    start_date      DATE         NOT NULL,
    end_date        DATE         NOT NULL,
    UNIQUE (semester, academic_year),
    CHECK (end_date > start_date)
);

-- Course offering = course + faculty member + term + section
CREATE TABLE course_offering (
    offering_id      SERIAL      PRIMARY KEY,
    course_id        INT         NOT NULL REFERENCES course (course_id),
    faculty_id       INT         NOT NULL REFERENCES faculty (faculty_id),
    term_id          INT         NOT NULL REFERENCES academic_term (term_id),
    section          INT         NOT NULL CHECK (section > 0),
    capacity         INT         NOT NULL CHECK (capacity > 0),
    delivery_mode    VARCHAR(10) NOT NULL CHECK (delivery_mode IN ('in-person', 'online', 'hybrid')),
    meeting_schedule VARCHAR(40) NOT NULL,
    room             VARCHAR(20),
    UNIQUE (course_id, term_id, section)
);

-- We never delete an enrollment that has evaluations, only change the status (rule 8)
CREATE TABLE enrollment (
    enrollment_id     SERIAL      PRIMARY KEY,
    student_id        INT         NOT NULL REFERENCES student (student_id),
    offering_id       INT         NOT NULL REFERENCES course_offering (offering_id),
    enrollment_status VARCHAR(10) NOT NULL DEFAULT 'enrolled'
        CHECK (enrollment_status IN ('enrolled', 'dropped')),
    enrolled_at       TIMESTAMP   NOT NULL,
    status_changed_at TIMESTAMP,
    UNIQUE (student_id, offering_id)
);


-- ---------------------------------------------------------------------
-- Evaluation forms, questions and periods
-- ---------------------------------------------------------------------
CREATE TABLE evaluation_form (
    form_id         SERIAL       PRIMARY KEY,
    title           VARCHAR(120) NOT NULL,
    description     TEXT,
    version         INT          NOT NULL CHECK (version > 0),
    created_at      TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    is_active       BOOLEAN      NOT NULL DEFAULT TRUE
);

-- The score range of a question is stored here: scale_min and scale_max (rule 5)
CREATE TABLE evaluation_question (
    question_id     SERIAL       PRIMARY KEY,
    form_id         INT          NOT NULL REFERENCES evaluation_form (form_id),
    question_text   VARCHAR(255) NOT NULL,
    category        VARCHAR(30)  NOT NULL
        CHECK (category IN ('Instruction', 'Course Content', 'Assessment', 'Communication', 'Overall')),
    display_order   INT          NOT NULL CHECK (display_order > 0),
    scale_min       INT          NOT NULL DEFAULT 1,
    scale_max       INT          NOT NULL DEFAULT 5,
    is_required     BOOLEAN      NOT NULL DEFAULT TRUE,
    CHECK (scale_min < scale_max),
    UNIQUE (form_id, display_order)
);

CREATE TABLE evaluation_period (
    period_id       SERIAL       PRIMARY KEY,
    offering_id     INT          NOT NULL REFERENCES course_offering (offering_id),
    form_id         INT          NOT NULL REFERENCES evaluation_form (form_id),
    opens_at        TIMESTAMP    NOT NULL,
    closes_at       TIMESTAMP    NOT NULL,
    min_responses   INT          NOT NULL DEFAULT 5 CHECK (min_responses > 0),
    created_at      TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (closes_at > opens_at)
);


-- ---------------------------------------------------------------------
-- Evaluations, answers, comments and moderation
-- ---------------------------------------------------------------------
-- Rule 3: one enrollment submits only one evaluation for one period
CREATE TABLE evaluation (
    evaluation_id    SERIAL      PRIMARY KEY,
    enrollment_id    INT         NOT NULL REFERENCES enrollment (enrollment_id),
    period_id        INT         NOT NULL REFERENCES evaluation_period (period_id),
    submitted_at     TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    expected_grade   CHAR(1)     NOT NULL CHECK (expected_grade IN ('A', 'B', 'C', 'D', 'F')),
    attendance_level VARCHAR(10) NOT NULL CHECK (attendance_level IN ('<50%', '50-75%', '75-90%', '>90%')),
    weekly_hours     INT         NOT NULL CHECK (weekly_hours BETWEEN 0 AND 40),
    UNIQUE (enrollment_id, period_id)
);

-- Rule 5: only one answer for one question in one evaluation
CREATE TABLE question_response (
    response_id     SERIAL       PRIMARY KEY,
    evaluation_id   INT          NOT NULL REFERENCES evaluation (evaluation_id),
    question_id     INT          NOT NULL REFERENCES evaluation_question (question_id),
    score           INT          NOT NULL,
    UNIQUE (evaluation_id, question_id)
);

-- One evaluation can have zero or one comment (UNIQUE evaluation_id)
CREATE TABLE written_feedback (
    feedback_id       SERIAL      PRIMARY KEY,
    evaluation_id     INT         NOT NULL UNIQUE REFERENCES evaluation (evaluation_id),
    comment_text      TEXT        NOT NULL CHECK (comment_text <> ''),
    created_at        TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    visibility_status VARCHAR(10) NOT NULL DEFAULT 'pending'
        CHECK (visibility_status IN ('pending', 'approved', 'rejected'))
);

-- Old reviews stay as history; the last review decides the visibility
CREATE TABLE feedback_review (
    review_id       SERIAL       PRIMARY KEY,
    feedback_id     INT          NOT NULL REFERENCES written_feedback (feedback_id),
    admin_id        INT          NOT NULL REFERENCES administrator (admin_id),
    decision        VARCHAR(10)  NOT NULL CHECK (decision IN ('approved', 'rejected')),
    reason_code     VARCHAR(20)  NOT NULL
        CHECK (reason_code IN ('ok', 'offensive', 'personal_attack', 'not_about_course', 'other')),
    review_note     VARCHAR(255),
    reviewed_at     TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    -- an approved comment has reason 'ok', a rejected comment needs a real reason
    CHECK ((decision = 'approved' AND reason_code = 'ok')
        OR (decision = 'rejected' AND reason_code <> 'ok'))
);
