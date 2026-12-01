"""
Team #15 - Faculty Evaluation & Student Feedback Platform
Phase 4 - Data generator

This script creates the file 02_DML.sql with INSERT statements for all tables.
It uses only standard Python (the random and datetime modules), no extra libraries.
All data is generated: there are no real students, faculty or evaluations.
The names are generated, and all emails are fictional university emails
(@fictional-uni.edu, students: @student.fictional-uni.edu), not real emails.

Note: Python is not part of this course, so we used AI to help us write this
data generation script. We checked the generated data with SQL queries to make
sure that it follows our business rules.

How to run:   python3 generate_data.py
Result:       02_DML.sql in the same folder

Main ideas:
- A fixed seed (random.seed(15)) gives the same data every time.
- Tables are filled in the order of the foreign keys, so every foreign key
  points to a row that already exists.
- The data follows our business rules: evaluations only from enrolled students,
  only inside the evaluation period, one answer for every question of the form,
  scores inside scale_min..scale_max, one primary department per faculty member,
  unique emails without upper/lower case in all four user tables.
- Every faculty member has a hidden "quality" value, and the scores are random
  around it, so the averages are different and the reports are more interesting.
- All main tables have at least 1,000 rows (course requirement), and the other
  tables are only as big as needed to stay realistic (about 42,000 records in total).
"""
import random
from datetime import date, datetime, timedelta

random.seed(15)

# The "today" of our data. Reports use the same date, so the results do not change.
REPORT_DATE = datetime(2026, 12, 1, 12, 0)

N_MANAGEMENT = 1000
N_ADMINISTRATOR = 1000
N_DEPARTMENT = 1000
N_FACULTY = 1000
N_STUDENT = 1000
N_COURSE = 1000
N_TERM = 1000
N_FORM = 1000
QUESTIONS_PER_FORM = 3
N_OFFERING = 1000
USED_TERMS = 13          # offerings are only in the last 13 terms (Fall 2022 - Fall 2026)
ACTIVE_DEPTS = 60        # most teaching happens in the first 60 departments (the others have little activity)

out = []


def q(value):
    """Turn a Python value into SQL text."""
    if value is None:
        return 'NULL'
    if isinstance(value, bool):
        return 'TRUE' if value else 'FALSE'
    if isinstance(value, (int, float)):
        return str(value)
    if isinstance(value, datetime):
        return "'" + value.strftime('%Y-%m-%d %H:%M:%S') + "'"
    if isinstance(value, date):
        return "'" + value.isoformat() + "'"
    return "'" + str(value).replace("'", "''") + "'"


def insert(table, columns, rows, batch=1000):
    """Write INSERT statements, 1000 rows in one statement.
    The first column is the SERIAL primary key (except in faculty_department).
    We do not write it in the INSERT: PostgreSQL gives the ids 1, 2, 3, ...
    in the same order as our Python lists, so the foreign keys are correct."""
    if table != 'faculty_department':
        columns = columns[1:]
        rows = [r[1:] for r in rows]
    out.append(f'\n-- {table}: {len(rows)} rows')
    for i in range(0, len(rows), batch):
        part = rows[i:i + batch]
        values = ',\n'.join('(' + ', '.join(q(v) for v in r) + ')' for r in part)
        out.append(f'INSERT INTO {table} ({", ".join(columns)}) VALUES\n{values};')
    print(f'{table:22s} {len(rows):>8,} rows')


# ---------------------------------------------------------------- names
FIRST_NAMES = ['Anush', 'Mane', 'Ani', 'Lilit', 'Nare', 'Mariam', 'Hasmik', 'Gayane', 'Armine', 'Siranush',
               'Tatevik', 'Meri', 'Lusine', 'Sona', 'Astghik', 'Elen', 'Narine', 'Karine', 'Milena', 'Diana',
               'Aram', 'Davit', 'Tigran', 'Hayk', 'Narek', 'Arman', 'Gor', 'Vahe', 'Artur', 'Levon',
               'Samvel', 'Ruben', 'Karen', 'Hovhannes', 'Gevorg', 'Arsen', 'Sargis', 'Mher', 'Ashot', 'Erik',
               'Anna', 'Maria', 'Emma', 'Sofia', 'David', 'Michael', 'John', 'Alex', 'Sarah', 'Daniel']
LAST_NAMES = ['Margaryan', 'Hakobyan', 'Petrosyan', 'Grigoryan', 'Sargsyan', 'Harutyunyan', 'Khachatryan',
              'Vardanyan', 'Gevorgyan', 'Mkrtchyan', 'Avetisyan', 'Karapetyan', 'Ghazaryan', 'Hovhannisyan',
              'Poghosyan', 'Manukyan', 'Aslanyan', 'Davtyan', 'Martirosyan', 'Abrahamyan', 'Baghdasaryan',
              'Simonyan', 'Galstyan', 'Asatryan', 'Melkonyan', 'Arakelyan', 'Stepanyan', 'Torosyan',
              'Zakaryan', 'Mnatsakanyan', 'Yeghiazaryan', 'Danielyan', 'Avagyan', 'Nersisyan', 'Ohanyan',
              'Smith', 'Johnson', 'Brown', 'Miller', 'Wilson']

used_emails = set()     # lower case emails of ALL four user tables (rule 9)


def make_person(domain):
    first = random.choice(FIRST_NAMES)
    last = random.choice(LAST_NAMES)
    base = f'{first}_{last}'.lower()
    email = f'{base}@{domain}'
    n = 1
    while email.lower() in used_emails:
        n += 1
        email = f'{base}{n}@{domain}'
    used_emails.add(email.lower())
    return first, last, email


def rand_date(start, end):
    return start + timedelta(days=random.randint(0, (end - start).days))


# ---------------------------------------------------------------- management
POSITIONS = ['Dean', 'Associate Dean', 'Department Chair', 'Program Chair', 'Vice Provost']
management = []
for i in range(1, N_MANAGEMENT + 1):
    f, l, e = make_person('fictional-uni.edu')
    management.append((i, e, f, l, random.choice(POSITIONS), rand_date(date(2005, 1, 1), date(2026, 8, 1))))
insert('management', ['manager_id', 'email', 'first_name', 'last_name', 'position_title', 'appointed_on'],
       management)

# ---------------------------------------------------------------- administrator
OFFICES = ['Registrar Office', 'Office of Quality Assurance', 'Student Affairs', 'Academic Affairs', 'IT Services']
administrator = []
for i in range(1, N_ADMINISTRATOR + 1):
    f, l, e = make_person('fictional-uni.edu')
    administrator.append((i, e, f, l, random.choice(OFFICES), random.random() > 0.05))
insert('administrator', ['admin_id', 'email', 'first_name', 'last_name', 'office', 'is_active'], administrator)
active_admins = [a[0] for a in administrator if a[5]]

# ---------------------------------------------------------------- department
# (base name, code prefix, school, course topics)
BASES = [
    ('Computer Science', 'CS', 'College of Science and Engineering',
     ['Introduction to Programming', 'Data Structures', 'Algorithms', 'Database Systems', 'Operating Systems',
      'Computer Networks', 'Theory of Computing', 'Software Engineering']),
    ('Data Science', 'DS', 'College of Science and Engineering',
     ['Statistics', 'Machine Learning', 'Data Visualization', 'Probability', 'Deep Learning', 'Big Data']),
    ('Engineering Sciences', 'ES', 'College of Science and Engineering',
     ['Engineering Physics', 'Circuits', 'Signals and Systems', 'Control Systems', 'Robotics']),
    ('Mathematics', 'MATH', 'College of Science and Engineering',
     ['Calculus', 'Linear Algebra', 'Discrete Mathematics', 'Differential Equations', 'Numerical Methods']),
    ('Business', 'BUS', 'College of Business and Economics',
     ['Principles of Management', 'Marketing', 'Accounting', 'Business Law', 'Operations Management']),
    ('Economics', 'ECON', 'College of Business and Economics',
     ['Microeconomics', 'Macroeconomics', 'Econometrics', 'Development Economics', 'Game Theory']),
    ('English and Communications', 'EC', 'College of Humanities and Social Sciences',
     ['Academic Writing', 'Public Speaking', 'Media Studies', 'Literature', 'Rhetoric']),
    ('Politics and Governance', 'PG', 'College of Humanities and Social Sciences',
     ['Political Theory', 'Comparative Politics', 'International Relations', 'Public Policy']),
    ('Armenian Studies', 'ARM', 'College of Humanities and Social Sciences',
     ['Armenian History', 'Armenian Language', 'Armenian Literature', 'Armenian Culture']),
    ('Public Health', 'PH', 'College of Health Sciences',
     ['Epidemiology', 'Biostatistics', 'Health Policy', 'Global Health']),
    ('Environmental Sciences', 'ENV', 'College of Science and Engineering',
     ['Ecology', 'Environmental Chemistry', 'Climate Change', 'Sustainable Development']),
    ('Law', 'LAW', 'School of Law',
     ['Constitutional Law', 'Contract Law', 'Human Rights Law', 'International Law']),
]
department = []
dept_base = {}           # department_id -> index in BASES
for i in range(1, N_DEPARTMENT + 1):
    b = (i - 1) % len(BASES)
    k = (i - 1) // len(BASES) + 1           # number inside the base
    name, prefix, school, _ = BASES[b]
    full_name = name if k == 1 else f'{name} Unit {k}'
    code = f'{prefix}{k:03d}'
    manager = i if i <= N_MANAGEMENT else random.randint(1, N_MANAGEMENT)
    department.append((i, manager, code, full_name, school, f'{code.lower()}@fictional-uni.edu'))
    dept_base[i] = b
insert('department', ['department_id', 'manager_id', 'dept_code', 'name', 'school', 'office_email'], department)

# ---------------------------------------------------------------- faculty
RANKS = ['Lecturer', 'Senior Lecturer', 'Assistant Professor', 'Associate Professor', 'Professor']
faculty = []
faculty_quality = {}       # hidden value, NOT stored in the database
faculty_active = {}
for i in range(1, N_FACULTY + 1):
    f, l, e = make_person('fictional-uni.edu')
    status = 'inactive' if random.random() < 0.08 else 'active'
    faculty.append((i, e, f, l, random.choice(RANKS),
                    random.choices(['full-time', 'part-time', 'visiting'], [6, 3, 1])[0],
                    rand_date(date(2000, 1, 1), date(2022, 6, 1)), status))
    faculty_quality[i] = random.uniform(2.6, 4.7)
    faculty_active[i] = status == 'active'
insert('faculty', ['faculty_id', 'email', 'first_name', 'last_name', 'academic_rank', 'employment_type',
                   'hire_date', 'status'], faculty)

# ---------------------------------------------------------------- faculty_department (M:N)
faculty_department = []
dept_faculty = {}          # department_id -> list of faculty ids
for fid in range(1, N_FACULTY + 1):
    hire = faculty[fid - 1][6]
    primary = random.randint(1, ACTIVE_DEPTS)
    faculty_department.append((fid, primary, 'primary', hire))
    dept_faculty.setdefault(primary, []).append(fid)
    if random.random() < 0.30:                      # some faculty also work in a second department
        joint = random.randint(1, N_DEPARTMENT)
        if joint != primary:
            faculty_department.append((fid, joint, 'joint', rand_date(hire, date(2024, 1, 1))))
            dept_faculty.setdefault(joint, []).append(fid)
insert('faculty_department', ['faculty_id', 'department_id', 'appointment_type', 'start_date'], faculty_department)

# ---------------------------------------------------------------- student
PROGRAMS = ['BS in Computer Science', 'BS in Data Science', 'BS in Engineering Sciences', 'BA in Business',
            'BA in English and Communications', 'BA in Politics and Governance', 'BS in Environmental Sciences',
            'MS in Computer and Information Science', 'MBA', 'Master of Public Health', 'LLM']
student = []
student_year = {}
for i in range(1, N_STUDENT + 1):
    f, l, e = make_person('student.fictional-uni.edu')
    year = random.randint(2018, 2026)
    status = 'graduated' if year <= 2021 and random.random() < 0.8 else ('inactive' if random.random() < 0.03 else 'active')
    student.append((i, e, f, l, random.choice(PROGRAMS), year, status))
    student_year[i] = year
insert('student', ['student_id', 'email', 'first_name', 'last_name', 'degree_program', 'admission_year',
                   'status'], student)

# ---------------------------------------------------------------- course
course = []
course_dept = {}
for i in range(1, N_COURSE + 1):
    d = (i - 1) % N_DEPARTMENT + 1
    b = dept_base[d]
    topic = random.choice(BASES[b][3])
    dept_code = department[d - 1][2]
    number = random.randint(100, 399)
    code = f'{dept_code}-{number}'
    level = 'graduate' if number >= 300 else 'undergraduate'
    course.append((i, d, code, topic if level == 'undergraduate' else f'Advanced {topic}', random.choice([1, 3, 3, 3, 4]),
                   level, f'This course covers the main topics of {topic.lower()}.'))
    course_dept[i] = d
insert('course', ['course_id', 'department_id', 'course_code', 'course_title', 'credits', 'level', 'description'],
       course)

# ---------------------------------------------------------------- academic_term
# Fall 2026 is the current term. To reach 1,000 rows we also generate older terms;
# course offerings use only the last 13 terms.
term_list = []
year = 2026
while len(term_list) < N_TERM:
    for sem in ['Fall', 'Summer', 'Spring']:
        if len(term_list) < N_TERM:
            if sem == 'Fall':
                term_list.append((sem, year, date(year, 8, 24), date(year, 12, 20)))
            elif sem == 'Summer':
                term_list.append((sem, year, date(year, 6, 1), date(year, 8, 10)))
            else:
                term_list.append((sem, year, date(year, 1, 19), date(year, 5, 15)))
    year -= 1
term_list.reverse()                       # oldest term gets term_id 1
academic_term = [(i + 1,) + t for i, t in enumerate(term_list)]
insert('academic_term', ['term_id', 'semester', 'academic_year', 'start_date', 'end_date'], academic_term)
used_terms = academic_term[-USED_TERMS:]
current_term = academic_term[-1]          # Fall 2026

# ---------------------------------------------------------------- evaluation_form + questions
QUESTION_POOL = {
    'Instruction': ['The instructor explained the material clearly.', 'The instructor was well prepared for classes.',
                    'The instructor used class time well.', 'The instructor made difficult topics understandable.'],
    'Course Content': ['The course content was useful for my studies.', 'The course materials were helpful.',
                       'The course was well organized.', 'The workload of the course was reasonable.'],
    'Assessment': ['The grading was fair.', 'The exams matched the course content.',
                   'The assignments helped me to learn.', 'The feedback on my work was useful.'],
    'Communication': ['The instructor answered questions well.', 'The instructor was available during office hours.',
                      'The instructor treated students with respect.', 'The instructor replied to emails on time.'],
    'Overall': ['Overall, I am satisfied with this course.', 'Overall, I would recommend this instructor.'],
}
evaluation_form, evaluation_question = [], []
form_questions = {}        # form_id -> list of question ids
question_category = {}     # question_id -> category
qid = 0
for i in range(1, N_FORM + 1):
    created = datetime(2015, 1, 1) + timedelta(days=int((i - 1) * 4.2))
    evaluation_form.append((i, f'Course and Instructor Evaluation v{i}',
                            'Standard end-of-term evaluation form for course offerings.', i, created, i > 900))
    # 3 questions: two different categories + one overall question
    cats = random.sample(['Instruction', 'Course Content', 'Assessment', 'Communication'], 2) + ['Overall']
    texts_used = set()
    form_questions[i] = []
    for order, cat in enumerate(cats, start=1):
        text = random.choice([t for t in QUESTION_POOL[cat] if t not in texts_used])
        texts_used.add(text)
        qid += 1
        evaluation_question.append((qid, i, text, cat, order, 1, 5, True))
        question_category[qid] = cat
        form_questions[i].append(qid)
insert('evaluation_form', ['form_id', 'title', 'description', 'version', 'created_at', 'is_active'], evaluation_form)
insert('evaluation_question', ['question_id', 'form_id', 'question_text', 'category', 'display_order',
                               'scale_min', 'scale_max', 'is_required'], evaluation_question)
active_forms = [f[0] for f in evaluation_form if f[5]]

# ---------------------------------------------------------------- course_offering
SCHEDULES = ['Mon/Wed 09:00-10:15', 'Mon/Wed 10:30-11:45', 'Mon/Wed 13:30-14:45', 'Tue/Thu 09:00-10:15',
             'Tue/Thu 12:00-13:15', 'Tue/Thu 15:00-16:15', 'Fri 09:00-11:45', 'Mon/Wed/Fri 16:30-17:20']
course_offering = []
offering_info = {}          # offering_id -> (course_id, faculty_id, term row)
next_section = {}
active_courses = [c for c, d in course_dept.items() if d <= ACTIVE_DEPTS]
for i in range(1, N_OFFERING + 1):
    term = used_terms[(i - 1) % USED_TERMS]
    c = random.choice(active_courses) if random.random() < 0.9 else random.randint(1, N_COURSE)
    candidates = dept_faculty.get(course_dept[c], [])
    if term == current_term:                        # inactive faculty do not teach now
        candidates = [f for f in candidates if faculty_active[f]]
    if candidates and random.random() < 0.85:
        fac = random.choice(candidates)
    else:
        fac = random.choice([f for f in range(1, N_FACULTY + 1) if term != current_term or faculty_active[f]])
    sec = next_section.get((c, term[0]), 0) + 1
    next_section[(c, term[0])] = sec
    mode = random.choices(['in-person', 'online', 'hybrid'], [7, 1, 2])[0]
    room = None if mode == 'online' else f'{random.randint(1, 4)}{random.randint(0, 3)}{random.randint(0, 9)}{random.choice("WE")}'
    course_offering.append([i, c, fac, term[0], sec, 0, mode, random.choice(SCHEDULES), room])
    offering_info[i] = (c, fac, term)

# ---------------------------------------------------------------- enrollment
students_by_year = {}
for s, y in student_year.items():
    students_by_year.setdefault(y, []).append(s)
enrollment = []
offering_enrollments = {}   # offering_id -> list of (enrollment_id, student_id, status)
eid = 0
for o in course_offering:
    oid, term = o[0], offering_info[o[0]][2]
    term_year = term[2]
    pool = [s for y in range(term_year - 4, term_year + 1) for s in students_by_year.get(y, [])]
    size = random.randint(5, 10)
    o[5] = max(size, random.choice([20, 25, 30, 35, 40]))       # capacity
    offering_enrollments[oid] = []
    for s in random.sample(pool, size):
        eid += 1
        enrolled_at = datetime.combine(term[3], datetime.min.time()) - timedelta(days=random.randint(1, 20),
                                                                                 hours=random.randint(0, 12))
        if random.random() < 0.08:
            status, changed = 'dropped', enrolled_at + timedelta(days=random.randint(5, 40))
        else:
            status, changed = 'enrolled', None
        enrollment.append((eid, s, oid, status, enrolled_at, changed))
        offering_enrollments[oid].append((eid, s, status))
insert('course_offering', ['offering_id', 'course_id', 'faculty_id', 'term_id', 'section', 'capacity',
                           'delivery_mode', 'meeting_schedule', 'room'], [tuple(o) for o in course_offering])
insert('enrollment', ['enrollment_id', 'student_id', 'offering_id', 'enrollment_status', 'enrolled_at',
                      'status_changed_at'], enrollment)

# ---------------------------------------------------------------- evaluation_period (one for each offering)
evaluation_period = []
period_info = {}
for o in course_offering:
    oid, term = o[0], offering_info[o[0]][2]
    end = datetime.combine(term[4], datetime.min.time())
    if term == current_term:
        opens = datetime(2026, 11, 23, 9, 0)
        closes = datetime(2026, 12, random.randint(2, 12), 23, 59)
        form = random.choice(active_forms)
    else:
        opens = end - timedelta(days=14) + timedelta(hours=9)
        closes = end + timedelta(hours=23, minutes=59)
        form = random.randint(1, N_FORM)
    min_resp = 3
    evaluation_period.append((oid, oid, form, opens, closes, min_resp, opens - timedelta(days=3)))
    period_info[oid] = (oid, form, opens, closes)
insert('evaluation_period', ['period_id', 'offering_id', 'form_id', 'opens_at', 'closes_at', 'min_responses',
                             'created_at'], evaluation_period)

# ---------------------------------------------------------------- evaluation, answers, comments, reviews
GRADES = ['A', 'B', 'C', 'D', 'F']
GRADE_VALUE = {'A': 4, 'B': 3, 'C': 2, 'D': 1, 'F': 0}
ATTENDANCE = ['<50%', '50-75%', '75-90%', '>90%']
ATTENDANCE_EFFECT = {'<50%': -0.45, '50-75%': -0.2, '75-90%': 0.0, '>90%': 0.1}
# students are usually a bit stricter about grading and a bit kinder about communication
CATEGORY_EFFECT = {'Instruction': 0.0, 'Course Content': -0.05, 'Assessment': -0.3, 'Communication': 0.15, 'Overall': 0.0}
POSITIVE = ['The instructor explains very clearly and is always ready to help.',
            'One of the best courses I took. The examples were very useful.',
            'Classes were interesting and well organized. I learned a lot.',
            'The professor gives good feedback and the grading is fair.',
            'Great course, the assignments helped me understand the topics.']
NEUTRAL = ['The course was okay, but some topics were too fast.',
           'Good content, but the workload was a bit high.',
           'The lectures were fine, more practical examples would help.',
           'Some classes were useful, some were boring.',
           'The course is useful, but the slides could be better.']
NEGATIVE = ['The explanations were not clear and the exams did not match the lectures.',
            'The grading was not transparent and feedback came very late.',
            'Classes were not organized and we did not know what to expect.',
            'The workload was too high compared to the credits.',
            'It was hard to get answers to our questions outside the class.']
INAPPROPRIATE = [('This instructor is useless and should be fired.', 'offensive'),
                 ('I hate this professor, worst person ever.', 'personal_attack'),
                 ('The cafeteria food was cold this semester.', 'not_about_course'),
                 ('Everyone knows this teacher has favorite students, terrible person.', 'personal_attack'),
                 ('Stupid course, stupid teacher.', 'offensive')]

evaluation, question_response, written_feedback, feedback_review = [], [], [], []
ev_id = resp_id = fb_id = rev_id = 0
for o in course_offering:
    oid = o[0]
    fac, term = offering_info[oid][1], offering_info[oid][2]
    _, form, opens, closes = period_info[oid]
    is_current = term == current_term
    participation = 0.0 if random.random() < 0.03 else random.uniform(0.45, 0.9)
    if is_current:
        participation *= 0.6            # the current period is still open
    last_time = min(closes, REPORT_DATE)
    window = int((last_time - opens).total_seconds())
    for (enr_id, stu, status) in offering_enrollments[oid]:
        if status != 'enrolled' or random.random() > participation:
            continue
        ev_id += 1
        submitted = opens + timedelta(seconds=random.randint(60, window))
        grade = random.choices(GRADES, [30, 35, 22, 9, 4])[0]
        attendance = random.choices(ATTENDANCE, [5, 15, 35, 45])[0]
        evaluation.append((ev_id, enr_id, oid, submitted, grade, attendance, random.randint(1, 15)))
        base = (faculty_quality[fac] + (GRADE_VALUE[grade] - 2.5) * 0.25 + ATTENDANCE_EFFECT[attendance]
                + random.gauss(0, 0.4))
        scores = []
        for qn in form_questions[form]:                      # one answer for EVERY question of the form
            score = min(5, max(1, round(base + CATEGORY_EFFECT[question_category[qn]] + random.gauss(0, 0.6))))
            scores.append(score)
            resp_id += 1
            question_response.append((resp_id, ev_id, qn, score))
        # about 30% of evaluations have a comment
        if random.random() < 0.30:
            fb_id += 1
            avg = sum(scores) / len(scores)
            bad = random.random() < 0.05
            if bad:
                text, reason = random.choice(INAPPROPRIATE)
            else:
                text = random.choice(POSITIVE if avg >= 4 else NEUTRAL if avg >= 3 else NEGATIVE)
            reviewed_at = submitted + timedelta(days=random.randint(1, 5), hours=random.randint(0, 8))
            if reviewed_at > REPORT_DATE:
                status_fb = 'pending'                        # not reviewed yet
            elif bad:
                status_fb = 'rejected'
                rev_id += 1
                feedback_review.append((rev_id, fb_id, random.choice(active_admins), 'rejected', reason,
                                        'The comment breaks the feedback rules.', reviewed_at))
            else:
                status_fb = 'approved'
                if random.random() < 0.08:                   # reviewed two times (second check after appeal)
                    rev_id += 1
                    feedback_review.append((rev_id, fb_id, random.choice(active_admins), 'rejected',
                                            'not_about_course', 'First check: not clear if it is about the course.',
                                            reviewed_at))
                    reviewed_at += timedelta(days=1)
                rev_id += 1
                feedback_review.append((rev_id, fb_id, random.choice(active_admins), 'approved', 'ok', None,
                                        reviewed_at))
            written_feedback.append((fb_id, ev_id, text, submitted, status_fb))

insert('evaluation', ['evaluation_id', 'enrollment_id', 'period_id', 'submitted_at', 'expected_grade',
                      'attendance_level', 'weekly_hours'], evaluation)
insert('question_response', ['response_id', 'evaluation_id', 'question_id', 'score'], question_response)
insert('written_feedback', ['feedback_id', 'evaluation_id', 'comment_text', 'created_at', 'visibility_status'],
       written_feedback)
insert('feedback_review', ['review_id', 'feedback_id', 'admin_id', 'decision', 'reason_code', 'review_note',
                           'reviewed_at'], feedback_review)

# ---------------------------------------------------------------- write the file
with open('02_DML.sql', 'w', encoding='utf-8') as f:
    f.write('-- =====================================================================\n'
            '-- Team #15 - Faculty Evaluation & Student Feedback Platform\n'
            '-- Phase 4 - DML script: fills all tables with generated data\n'
            '-- This file was created by generate_data.py (fixed seed 15).\n'
            '-- Run it after 01_DDL.sql.\n'
            '-- =====================================================================\n'
            'BEGIN;\n')
    f.write('\n'.join(out))
    f.write('\n\nCOMMIT;\n')
print('02_DML.sql written')
