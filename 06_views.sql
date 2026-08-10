-- ============================================================
-- 06_views.sql
-- ============================================================
USE `seoulfreeschool`;
-- =========================================================
-- Dashboard View
-- =========================================================

DROP VIEW IF EXISTS vw_dashboard;

CREATE VIEW vw_dashboard AS

SELECT

    (
        SELECT COUNT(*)
        FROM student
        WHERE status = '재학'
    ) AS current_students,

    (
        SELECT COALESCE(
            SUM(amount),
            0
        )
        FROM monthly_bill_item
        WHERE status = '미납'
    ) AS unpaid_total,

    (
        SELECT COALESCE(
            SUM(amount),
            0
        )
        FROM monthly_bill_item
    ) AS total_billed,

    (
        SELECT COALESCE(
            SUM(amount),
            0
        )
        FROM payment
    ) AS total_paid;