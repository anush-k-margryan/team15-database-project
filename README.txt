Team #15 - Faculty Evaluation & Student Feedback Platform
Phase Four - Final Project Delivery
Anush Margaryan, Mane Hakobyan
=====================================================================

FILES
-----
Team15_ERD_final.png        Finalized ERD (image)
Team15_ERD_final.drawio     The same ERD, draw.io (XML) file
Queries_Specification.pdf   Queries specification (14 queries, SQL and real results)
01_DDL.sql                  Creates the whole database schema (17 tables, constraints,
                            unique indexes on lower(email), partial unique index)
02_DML.sql                  Fills the database (42,287 records, at least 1,000 rows
                            in every main table)
generate_data.py            Python script that created 02_DML.sql
03_PLpgSQL.sql              7 functions, 8 triggers, 2 views, 4 indexes
                            with EXPLAIN ANALYZE before/after, transaction examples,
                            and tests (one correct and one wrong example per trigger)
04_Reports.sql              The 14 report queries from the Queries Specification
Reflective_Report.pdf       Short reflective report
run_all.sh                  Runs all scripts in the correct order on a new database
outputs/                    The output of every script from our test run


HOW TO RUN
----------

1) Create a new database, for example:
       createdb team15
2) Run the scripts IN THIS ORDER:
       psql -d team15 -f 01_DDL.sql
       psql -d team15 -f 02_DML.sql
       psql -d team15 -f 03_PLpgSQL.sql
       psql -d team15 -f 04_Reports.sql

Important notes:
- 03_PLpgSQL.sql must run before 04_Reports.sql, because query 10 uses the
  function fn_offering_avg_score.
- 03_PLpgSQL.sql contains 12 statements that are WRONG ON PURPOSE (marked
  "EXPECTED ERROR"). They show that triggers, constraints and functions stop
  bad data. Run this file WITHOUT "-v ON_ERROR_STOP=1", so psql continues after
  these errors. The correct test examples are inside BEGIN ... ROLLBACK, so the
  data does not change after the tests.
- To run the project again, start again from 01_DDL.sql. It deletes the old
  tables (and with them the triggers, views and indexes) and creates them again.
- Our data uses 2026-12-01 12:00 as "today". Queries and tests that need the
  current time use this fixed date, so the results are the same on every computer.


DATA GENERATION
---------------
All data is generated. We did not use real university data or any external dataset.
The names are generated, and all emails are fictional university emails
(@fictional-uni.edu, students: @student.fictional-uni.edu), not real emails.
Python is not part of this course, so we used AI to help us write the data
generation script (generate_data.py). We checked the generated data with SQL
queries to make sure that it follows our business rules.
generate_data.py uses only standard Python 3 (modules random and datetime) with
a fixed seed (15), so it always creates the same 02_DML.sql:
       python3 generate_data.py
The generator follows the business rules of the database (evaluations only from
enrolled students inside the evaluation period, one answer for every question of
the form, scores in scale_min..scale_max, one primary department per faculty
member, unique emails without upper/lower case in all user tables).
Every main table has at least 1,000 rows. The other tables have only as many
rows as needed to be realistic. To have 1,000 rows, ACADEMIC_TERM also has old
terms, but course offerings are only in the last 13 terms (Fall 2022 - Fall 2026).
