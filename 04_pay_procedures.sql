USE `seoulfreeschool`;
-- ============================================================
-- 04_pay_procedures.sql
-- ============================================================

-- ============================================================
-- SECTION 1. 가족(family)
-- ============================================================

-- [03_school.sql 원본 대체] 부모1만 받던 것을 부모1+부모2 전부 받도록 확장
DROP PROCEDURE IF EXISTS sp_family_create;
DELIMITER //
CREATE PROCEDURE sp_family_create(
    IN p_parent1_name  VARCHAR(50),
    IN p_parent1_email VARCHAR(100),
    IN p_parent1_phone VARCHAR(20),
    IN p_parent2_name  VARCHAR(50),
    IN p_parent2_email VARCHAR(100),
    IN p_parent2_phone VARCHAR(20)
)
BEGIN
    INSERT INTO family
        (parent1_name, parent1_email, parent1_phone,
         parent2_name, parent2_email, parent2_phone)
    VALUES
        (p_parent1_name, p_parent1_email, p_parent1_phone,
         p_parent2_name, p_parent2_email, p_parent2_phone);

    SELECT LAST_INSERT_ID() AS family_id;
END//
DELIMITER ;

-- [신규] 가족 정보 수정 (기존엔 없었음)
DROP PROCEDURE IF EXISTS sp_family_update;
DELIMITER //
CREATE PROCEDURE sp_family_update(
    IN p_family_id     BIGINT,
    IN p_parent1_name  VARCHAR(50),
    IN p_parent1_email VARCHAR(100),
    IN p_parent1_phone VARCHAR(20),
    IN p_parent2_name  VARCHAR(50),
    IN p_parent2_email VARCHAR(100),
    IN p_parent2_phone VARCHAR(20)
)
BEGIN
    UPDATE family
       SET parent1_name  = p_parent1_name,
           parent1_email = p_parent1_email,
           parent1_phone = p_parent1_phone,
           parent2_name  = p_parent2_name,
           parent2_email = p_parent2_email,
           parent2_phone = p_parent2_phone
     WHERE id = p_family_id;
END//
DELIMITER ;

-- [신규] 가족 삭제 (기존엔 없었음)
DROP PROCEDURE IF EXISTS sp_family_delete;
DELIMITER //
CREATE PROCEDURE sp_family_delete(
    IN p_family_id BIGINT
)
BEGIN
    -- student.family_id 는 ON DELETE CASCADE 이므로 소속 학생도 함께 삭제됨
    DELETE FROM family WHERE id = p_family_id;
END//
DELIMITER ;

-- [신규] 가족 단건 조회
DROP PROCEDURE IF EXISTS sp_family_get_one;
DELIMITER //
CREATE PROCEDURE sp_family_get_one(
    IN p_family_id BIGINT
)
BEGIN
    SELECT * FROM family WHERE id = p_family_id;
END//
DELIMITER ;

-- [03_school.sql 원본 그대로 유지]
DROP PROCEDURE IF EXISTS sp_family_get_all;
DELIMITER //
CREATE PROCEDURE sp_family_get_all()
BEGIN
    SELECT * FROM family;
END//
DELIMITER ;


-- ============================================================
-- SECTION 2. 학생(student)
-- ============================================================

-- [03_school.sql 원본 대체] status 고정('재학')이던 것을 상태/학년/재학시작일/
--                            교사자녀/방과후 여부까지 전부 받도록 확장
DROP PROCEDURE IF EXISTS sp_student_create;
DELIMITER //
CREATE PROCEDURE sp_student_create(
    IN p_family_id         BIGINT,
    IN p_name              VARCHAR(50),
    IN p_birth              DATE,
    IN p_grade              INT,
    IN p_status              VARCHAR(20),
    IN p_enrolled_at        DATE,
    IN p_is_teacher_child   TINYINT(1),
    IN p_is_after_school    TINYINT(1)
)
BEGIN
    DECLARE v_status VARCHAR(20);
    SET v_status = COALESCE(p_status, '재학');

    INSERT INTO student
        (family_id, name, birth_date, grade, status, enrolled_at,
         is_teacher_child, is_after_school)
    VALUES
        (p_family_id, p_name, p_birth, p_grade, v_status, p_enrolled_at,
         COALESCE(p_is_teacher_child, 0), COALESCE(p_is_after_school, 0));

    INSERT INTO student_status_history (student_id, status)
    VALUES (LAST_INSERT_ID(), v_status);

    SELECT LAST_INSERT_ID() AS student_id;
END//
DELIMITER ;

-- [신규] 학생 기본정보 수정 (상태값은 이력 관리를 위해 sp_student_update_status 로 별도 처리)
DROP PROCEDURE IF EXISTS sp_student_update;
DELIMITER //
CREATE PROCEDURE sp_student_update(
    IN p_student_id        BIGINT,
    IN p_name               VARCHAR(50),
    IN p_birth               DATE,
    IN p_grade               INT,
    IN p_enrolled_at         DATE,
    IN p_is_teacher_child    TINYINT(1),
    IN p_is_after_school     TINYINT(1)
)
BEGIN
    UPDATE student
       SET name             = p_name,
           birth_date       = p_birth,
           grade            = p_grade,
           enrolled_at      = p_enrolled_at,
           is_teacher_child = p_is_teacher_child,
           is_after_school  = p_is_after_school
     WHERE id = p_student_id;
END//
DELIMITER ;

-- [신규] 학생 삭제 (기존엔 없었음)
DROP PROCEDURE IF EXISTS sp_student_delete;
DELIMITER //
CREATE PROCEDURE sp_student_delete(
    IN p_student_id BIGINT
)
BEGIN
    DELETE FROM student WHERE id = p_student_id;
END//
DELIMITER ;

-- [03_school.sql 원본 그대로 유지] 상태 변경 + 이력 적재
DROP PROCEDURE IF EXISTS sp_student_update_status;
DELIMITER //
CREATE PROCEDURE sp_student_update_status(
    IN p_student_id BIGINT,
    IN p_status VARCHAR(20)
)
BEGIN
    UPDATE student
       SET status = p_status
     WHERE id = p_student_id;

    INSERT INTO student_status_history
        (student_id, status)
    VALUES
        (p_student_id, p_status);
END//
DELIMITER ;

-- [신규] 가족/학생 명부 화면의 목록(재학순위·월교육비 자동계산 포함)
DROP PROCEDURE IF EXISTS sp_student_list_with_billing;
DELIMITER //
CREATE PROCEDURE sp_student_list_with_billing(
    IN p_status VARCHAR(20),
    IN p_grade  INT
)
BEGIN
    SELECT
        s.id, s.family_id,
        f.parent1_name, f.parent1_email, f.parent1_phone,
        f.parent2_name, f.parent2_email, f.parent2_phone,
        s.name AS student_name, s.birth_date, s.enrolled_at, s.grade, s.status,
        s.is_teacher_child, s.is_after_school,
        vb.enroll_order, vb.monthly_fee,
        h.changed_at AS status_changed_at
    FROM student s
    JOIN family f ON f.id = s.family_id
    JOIN vw_student_billing vb ON vb.student_id = s.id
    LEFT JOIN (
        SELECT student_id, MAX(changed_at) AS changed_at
        FROM student_status_history
        GROUP BY student_id
    ) h ON h.student_id = s.id
    WHERE (p_status IS NULL OR s.status = p_status)
      AND (p_grade IS NULL OR s.grade = p_grade)
    ORDER BY s.id DESC;
END//
DELIMITER ;

-- [신규] "가족 모아보기" 모달용 상세 조회 (가족정보 + 상태변경 이력)
DROP PROCEDURE IF EXISTS sp_student_get_family_detail;
DELIMITER //
CREATE PROCEDURE sp_student_get_family_detail(
    IN p_student_id BIGINT
)
BEGIN
    SELECT s.*, f.parent1_name, f.parent1_email, f.parent1_phone,
           f.parent2_name, f.parent2_email, f.parent2_phone
      FROM student s
      JOIN family f ON f.id = s.family_id
     WHERE s.id = p_student_id;

    SELECT * FROM student_status_history
     WHERE student_id = p_student_id
     ORDER BY changed_at DESC;
END//
DELIMITER ;


-- ============================================================
-- SECTION 3. 입학 기금(fund)
-- ============================================================

-- [신규] 입학 기금 대장 화면의 목록 (재학순위/기준액 자동계산 포함)
DROP PROCEDURE IF EXISTS sp_fund_list;
DELIMITER //
CREATE PROCEDURE sp_fund_list(
    IN p_status VARCHAR(20)
)
BEGIN
    SELECT
        fu.id AS fund_id,
        s.id AS student_id, s.family_id,
        f.parent1_name AS family_name,
        s.name AS student_name, s.status,
        vb.enroll_order,
        COALESCE(fu.join_fee_paid, 0)         AS union_fee,
        COALESCE(fu.development_fee_paid, 0)  AS dev_fee,
        COALESCE(fu.facility_fee_paid, 0)     AS build_fee,
        COALESCE(fu.refund_type, '해당없음')   AS refund_status,
        vb.fund_standard_amount               AS dev_std,
        vb.fund_standard_amount               AS build_std
    FROM student s
    JOIN family f ON f.id = s.family_id
    JOIN vw_student_billing vb ON vb.student_id = s.id
    LEFT JOIN fund fu ON fu.student_id = s.id
    WHERE (p_status IS NULL OR s.status = p_status)
    ORDER BY s.id DESC;
END//
DELIMITER ;

-- [신규] 학생별 기금 레코드가 없으면 생성, 있으면 갱신 (행 단위 "저장" 버튼과 1:1 대응)
DROP PROCEDURE IF EXISTS sp_fund_upsert;
DELIMITER //
CREATE PROCEDURE sp_fund_upsert(
    IN p_student_id  BIGINT,
    IN p_union_fee   INT,
    IN p_dev_fee     INT,
    IN p_build_fee   INT,
    IN p_refund_type VARCHAR(20)
)
BEGIN
    DECLARE v_family_id BIGINT;
    DECLARE v_fund_id   BIGINT;

    SELECT family_id INTO v_family_id FROM student WHERE id = p_student_id;
    SELECT id INTO v_fund_id FROM fund WHERE student_id = p_student_id LIMIT 1;

    IF v_fund_id IS NULL THEN
        INSERT INTO fund
            (family_id, student_id, join_fee_paid, development_fee_paid,
             facility_fee_paid, refund_type)
        VALUES
            (v_family_id, p_student_id, p_union_fee, p_dev_fee,
             p_build_fee, p_refund_type);
    ELSE
        UPDATE fund
           SET join_fee_paid        = p_union_fee,
               development_fee_paid = p_dev_fee,
               facility_fee_paid    = p_build_fee,
               refund_type          = p_refund_type,
               updated_at           = NOW()
         WHERE id = v_fund_id;
    END IF;

    SELECT p_student_id AS student_id, p_union_fee AS union_fee,
           p_dev_fee AS dev_fee, p_build_fee AS build_fee,
           p_refund_type AS refund_status;
END//
DELIMITER ;


-- ============================================================
-- SECTION 4. 월별 납부 장부(ledger) / 청구 생성 / 납부확인·취소
--
-- [03/04 원본 대체] 아래 3개 프로시저가 04_billing.sql 의
--   sp_create_monthly_bill, sp_add_bill_item, sp_payment_create 를 완전히 대체합니다.
--   (할인·일할계산 반영 + 정확한 청구항목 지정 납부확인/취소 지원)
-- ============================================================

-- 청구 기준월 대상 재학생 전원에 대해 할인·일할계산을 반영하여 청구 항목을 일괄 생성
DROP PROCEDURE IF EXISTS sp_generate_monthly_bill;
DELIMITER //
CREATE PROCEDURE sp_generate_monthly_bill(
    IN p_year  INT,
    IN p_month INT
)
BEGIN
    DECLARE done INT DEFAULT 0;
    DECLARE v_student_id      BIGINT;
    DECLARE v_enrolled_at     DATE;
    DECLARE v_is_teacher      TINYINT(1);
    DECLARE v_is_after        TINYINT(1);

    DECLARE v_bill_id         BIGINT;
    DECLARE v_month_start     DATE;
    DECLARE v_month_end       DATE;
    DECLARE v_days_in_month   INT;
    DECLARE v_active_days     INT;

    DECLARE v_base            INT;
    DECLARE v_discount        INT;
    DECLARE v_final           INT;
    DECLARE v_prorate_note    VARCHAR(100);
    DECLARE v_memo            VARCHAR(255);

    DECLARE cur CURSOR FOR
        SELECT s.id, s.enrolled_at, s.is_teacher_child, s.is_after_school
          FROM student s
         WHERE s.status = '재학';
    DECLARE CONTINUE HANDLER FOR NOT FOUND SET done = 1;

    SET v_month_start   = STR_TO_DATE(CONCAT(p_year, '-', p_month, '-01'), '%Y-%m-%d');
    SET v_month_end     = LAST_DAY(v_month_start);
    SET v_days_in_month = DAY(v_month_end);

    -- 해당 회차가 없으면 생성 (이미 있으면 그대로 사용 -> 재실행 시 중복 생성 방지)
    INSERT INTO monthly_bill (year, month)
    VALUES (p_year, p_month)
    ON DUPLICATE KEY UPDATE year = year;

    SELECT id INTO v_bill_id FROM monthly_bill WHERE year = p_year AND month = p_month;

    OPEN cur;
    read_loop: LOOP
        FETCH cur INTO v_student_id, v_enrolled_at, v_is_teacher, v_is_after;
        IF done THEN
            LEAVE read_loop;
        END IF;

        -- 이미 해당 회차에 생성된 학생은 건너뜀 (재실행 안전)
        IF NOT EXISTS (
            SELECT 1 FROM monthly_bill_item
             WHERE bill_id = v_bill_id AND student_id = v_student_id
        ) THEN

            SELECT CAST(`value` AS UNSIGNED) INTO v_base
              FROM settings WHERE `key` = 'MONTHLY_FEE_BASE';

            IF v_is_after = 1 THEN
                SET v_base = v_base + (
                    SELECT CAST(`value` AS UNSIGNED) FROM settings
                     WHERE `key` = 'MONTHLY_FEE_AFTERSCHOOL_ADDON'
                );
            END IF;

            SET v_discount     = 0;
            SET v_final        = v_base;
            SET v_prorate_note = NULL;
            SET v_memo         = NULL;

            IF v_is_teacher = 1 THEN
                SET v_discount = v_base;
                SET v_final    = 0;
                SET v_memo     = '교사자녀 면제';
            ELSEIF v_is_after = 1 THEN
                SET v_memo = '방과후 포함';
            END IF;

            -- 이번 달 중 편입(enrolled_at 이 이번 달에 속함)한 경우 일할 계산
            IF v_enrolled_at IS NOT NULL
               AND v_enrolled_at BETWEEN v_month_start AND v_month_end THEN
                SET v_active_days  = v_days_in_month - DAY(v_enrolled_at) + 1;
                SET v_final        = ROUND(v_final * v_active_days / v_days_in_month);
                SET v_prorate_note = CONCAT(v_active_days, '/', v_days_in_month, '일 (편입 일할계산)');
            END IF;

            INSERT INTO monthly_bill_item
                (bill_id, student_id, amount, base_amount, discount_amount,
                 memo, prorate_note, status)
            VALUES
                (v_bill_id, v_student_id, v_final, v_base, v_discount,
                 v_memo, v_prorate_note,
                 IF(v_final = 0, '면제', '미납'));
        END IF;

    END LOOP;
    CLOSE cur;

    SELECT * FROM monthly_bill_item WHERE bill_id = v_bill_id ORDER BY student_id;
END//
DELIMITER ;

-- 월별 납부 장부 화면 조회
DROP PROCEDURE IF EXISTS sp_ledger_list;
DELIMITER //
CREATE PROCEDURE sp_ledger_list(
    IN p_year   INT,
    IN p_month  INT,
    IN p_status VARCHAR(20)
)
BEGIN
    SELECT
        mbi.id, mb.year, mb.month,
        s.id AS student_id, s.name AS student_name, s.grade,
        f.parent1_email, f.parent2_email,
        mbi.base_amount, mbi.discount_amount, mbi.amount,
        mbi.status, mbi.paid_at, mbi.memo, mbi.prorate_note, mbi.cancel_reason
    FROM monthly_bill_item mbi
    JOIN monthly_bill mb ON mb.id = mbi.bill_id
    JOIN student s ON s.id = mbi.student_id
    JOIN family f ON f.id = s.family_id
    WHERE mb.year = p_year AND mb.month = p_month
      AND (p_status IS NULL OR mbi.status = p_status)
    ORDER BY s.id;
END//
DELIMITER ;

-- 특정 청구 항목을 "완납" 처리 (정확한 bill_item_id 지정 -> 추측 매칭 문제 해결)
DROP PROCEDURE IF EXISTS sp_bill_item_mark_paid;
DELIMITER //
CREATE PROCEDURE sp_bill_item_mark_paid(
    IN p_bill_item_id BIGINT,
    IN p_method       VARCHAR(50)
)
BEGIN
    DECLARE v_student_id BIGINT;
    DECLARE v_amount     INT;

    SELECT student_id, amount INTO v_student_id, v_amount
      FROM monthly_bill_item WHERE id = p_bill_item_id;

    UPDATE monthly_bill_item
       SET status = '완납', paid_at = NOW(), cancel_reason = NULL
     WHERE id = p_bill_item_id;

    INSERT INTO payment (student_id, bill_item_id, amount, paid_date, method)
    VALUES (v_student_id, p_bill_item_id, v_amount, NOW(), p_method);
END//
DELIMITER ;

-- 납부취소: 완납 -> 미납으로 되돌리고 사유를 기록, 연결된 payment 레코드 삭제
DROP PROCEDURE IF EXISTS sp_bill_item_cancel_payment;
DELIMITER //
CREATE PROCEDURE sp_bill_item_cancel_payment(
    IN p_bill_item_id BIGINT,
    IN p_reason       VARCHAR(255)
)
BEGIN
    UPDATE monthly_bill_item
       SET status = '미납', paid_at = NULL, cancel_reason = p_reason
     WHERE id = p_bill_item_id;

    DELETE FROM payment WHERE bill_item_id = p_bill_item_id;
END//
DELIMITER ;


-- ============================================================
-- SECTION 5. 은행 엑셀 자동 매칭 (월별 납부 장부 화면 기능)
-- ============================================================

DROP PROCEDURE IF EXISTS sp_payment_match_bank_row;
DELIMITER //
CREATE PROCEDURE sp_payment_match_bank_row(
    IN p_import_log_id   BIGINT,
    IN p_depositor_name  VARCHAR(100),
    IN p_amount          INT,
    IN p_year            INT,
    IN p_month           INT
)
BEGIN
    DECLARE v_bill_item_id BIGINT;
    DECLARE v_student_id   BIGINT;

    SELECT mbi.id, mbi.student_id
      INTO v_bill_item_id, v_student_id
      FROM monthly_bill_item mbi
      JOIN monthly_bill mb ON mb.id = mbi.bill_id
      JOIN student s ON s.id = mbi.student_id
     WHERE mb.year = p_year AND mb.month = p_month
       AND mbi.status = '미납'
       AND mbi.amount = p_amount
       AND s.name LIKE CONCAT('%', p_depositor_name, '%')
     ORDER BY mbi.id
     LIMIT 1;

    INSERT INTO bank_transaction_staging
        (import_log_id, raw_depositor_name, raw_amount,
         matched_student_id, matched_bill_item_id, match_status)
    VALUES
        (p_import_log_id, p_depositor_name, p_amount,
         v_student_id, v_bill_item_id,
         IF(v_bill_item_id IS NOT NULL, '자동매칭', '수동확인필요'));

    IF v_bill_item_id IS NOT NULL THEN
        CALL sp_bill_item_mark_paid(v_bill_item_id, '계좌이체(자동매칭)');
    END IF;

    SELECT v_bill_item_id AS matched_bill_item_id, v_student_id AS matched_student_id;
END//
DELIMITER ;


-- ============================================================
-- SECTION 6. 대시보드 요약
-- ============================================================

DROP PROCEDURE IF EXISTS sp_dashboard_summary;
DELIMITER //
CREATE PROCEDURE sp_dashboard_summary(
    IN p_year  INT,
    IN p_month INT
)
BEGIN
    DECLARE v_enrolled     INT;
    DECLARE v_total_cnt    INT;
    DECLARE v_paid_cnt     INT;
    DECLARE v_unpaid_total INT;
    DECLARE v_fund_total   BIGINT;

    SELECT COUNT(*) INTO v_enrolled FROM student WHERE status = '재학';

    SELECT COUNT(*), COALESCE(SUM(CASE WHEN mbi.status = '완납' THEN 1 ELSE 0 END), 0)
      INTO v_total_cnt, v_paid_cnt
      FROM monthly_bill_item mbi
      JOIN monthly_bill mb ON mb.id = mbi.bill_id
     WHERE mb.year = p_year AND mb.month = p_month;

    SELECT COALESCE(SUM(amount), 0) INTO v_unpaid_total
      FROM monthly_bill_item mbi
      JOIN monthly_bill mb ON mb.id = mbi.bill_id
     WHERE mb.year = p_year AND mb.month = p_month AND mbi.status = '미납';

    SELECT COALESCE(SUM(join_fee_paid + development_fee_paid + facility_fee_paid), 0)
      INTO v_fund_total
      FROM fund;

    SELECT
        v_enrolled AS enrolled_count,
        IF(v_total_cnt = 0, 0, ROUND(v_paid_cnt / v_total_cnt * 100)) AS monthly_collection_rate,
        v_unpaid_total AS monthly_unpaid_total,
        (v_fund_total * 10000) AS total_fund_collected;  -- 기금은 만원 단위 저장 -> 원 단위로 환산
END//
DELIMITER ;

DROP PROCEDURE IF EXISTS sp_dashboard_recent_payments;
DELIMITER //
CREATE PROCEDURE sp_dashboard_recent_payments(
    IN p_limit INT
)
BEGIN
    SELECT
        p.id, s.name AS student_name,
        CONCAT(mb.year, '-', LPAD(mb.month, 2, '0')) AS bill_month,
        p.amount, p.paid_date AS confirmed_at
    FROM payment p
    JOIN student s ON s.id = p.student_id
    LEFT JOIN monthly_bill_item mbi ON mbi.id = p.bill_item_id
    LEFT JOIN monthly_bill mb ON mb.id = mbi.bill_id
    ORDER BY p.paid_date DESC
    LIMIT p_limit;
END//
DELIMITER ;


-- ============================================================
-- SECTION 7. 엑셀 업로드 이력
-- ============================================================

DROP PROCEDURE IF EXISTS sp_excel_import_log_create;
DELIMITER //
CREATE PROCEDURE sp_excel_import_log_create(
    IN p_type          VARCHAR(30),
    IN p_file_name     VARCHAR(255),
    IN p_imported      INT,
    IN p_skipped       INT,
    IN p_error_detail  TEXT,
    IN p_created_by    INT
)
BEGIN
    INSERT INTO excel_import_log
        (import_type, file_name, imported_rows, skipped_rows, error_detail, created_by)
    VALUES
        (p_type, p_file_name, p_imported, p_skipped, p_error_detail, p_created_by);

    SELECT LAST_INSERT_ID() AS import_log_id;
END//
DELIMITER ;

DROP PROCEDURE IF EXISTS sp_excel_import_log_list;
DELIMITER //
CREATE PROCEDURE sp_excel_import_log_list(
    IN p_type VARCHAR(30)
)
BEGIN
    SELECT l.*, u.name AS created_by_name
      FROM excel_import_log l
      LEFT JOIN users u ON u.id = l.created_by
     WHERE (p_type IS NULL OR l.import_type = p_type)
     ORDER BY l.created_at DESC;
END//
DELIMITER ;


-- ============================================================
-- SECTION 8. 관리자 계정 관리 (users / admin_users 이원화 정리)
-- ============================================================

DROP PROCEDURE IF EXISTS sp_admin_account_list;
DELIMITER //
CREATE PROCEDURE sp_admin_account_list()
BEGIN
    SELECT id, email, name, phone, role, status, last_login, created_at
      FROM users
     WHERE role IN ('ADMIN', 'OPERATOR')
     ORDER BY id DESC;
END//
DELIMITER ;

DROP PROCEDURE IF EXISTS sp_admin_account_update_role;
DELIMITER //
CREATE PROCEDURE sp_admin_account_update_role(
    IN p_user_id BIGINT,
    IN p_role    VARCHAR(20),
    IN p_status  CHAR(1)
)
BEGIN
    UPDATE users
       SET role = p_role,
           status = COALESCE(p_status, status)
     WHERE id = p_user_id;
END//
DELIMITER ;

DROP PROCEDURE IF EXISTS sp_admin_account_reset_password;
DELIMITER //
CREATE PROCEDURE sp_admin_account_reset_password(
    IN p_user_id BIGINT,
    IN p_new_password_hash VARCHAR(255)
)
BEGIN
    UPDATE users SET password = p_new_password_hash WHERE id = p_user_id;
END//
DELIMITER ;

-- ============================================================
-- 끝
-- ============================================================
