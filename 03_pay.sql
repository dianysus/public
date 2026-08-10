USE `sfs_intranet`;

-- ============================================================
-- 03_pay.sql
-- ============================================================

-- ============================================================
-- SECTION 1. 가족 / 학생
-- ============================================================

CREATE TABLE IF NOT EXISTS family (
  id BIGINT NOT NULL AUTO_INCREMENT,
  parent1_name VARCHAR(50),
  parent1_email VARCHAR(100),
  parent1_phone VARCHAR(20),
  parent2_name VARCHAR(50),
  parent2_email VARCHAR(100),
  parent2_phone VARCHAR(20),
  created_at DATETIME DEFAULT CURRENT_TIMESTAMP,

  PRIMARY KEY (id),

  KEY idx_parent1_email (parent1_email),
  KEY idx_parent1_phone (parent1_phone),
  KEY idx_parent2_email (parent2_email)

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;


CREATE TABLE IF NOT EXISTS student (
  id BIGINT NOT NULL AUTO_INCREMENT,
  family_id BIGINT NULL,

  name VARCHAR(50),

  birth_date DATE,

  enrolled_at DATE NULL
      COMMENT '재학 시작일(재학 순위 / 월중 편입 일할계산 기준)',

  grade INT,

  status VARCHAR(20),

  is_teacher_child TINYINT(1)
      DEFAULT 0,

  is_after_school TINYINT(1)
      DEFAULT 0,

  created_at DATETIME
      DEFAULT CURRENT_TIMESTAMP,

  PRIMARY KEY (id),

  KEY idx_family (
      family_id
  ),

  KEY idx_status (
      status
  ),

  KEY idx_student_name (
      name
  ),

  KEY idx_student_grade (
      grade
  ),

  KEY idx_student_enrolled_at (
      enrolled_at
  ),

  KEY idx_student_family_status (
      family_id,
      status
  ),

  CONSTRAINT fk_student_family
      FOREIGN KEY (family_id)
      REFERENCES family(id)
      ON DELETE CASCADE

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;


CREATE TABLE IF NOT EXISTS student_status_history (
  id BIGINT NOT NULL AUTO_INCREMENT,

  student_id BIGINT NULL,

  status VARCHAR(20),

  changed_at DATETIME
      DEFAULT CURRENT_TIMESTAMP,

  PRIMARY KEY (id),

  KEY idx_student (
      student_id
  ),

  KEY idx_student_changed (
      student_id,
      changed_at
  ),

  CONSTRAINT fk_status_student
      FOREIGN KEY (student_id)
      REFERENCES student(id)
      ON DELETE CASCADE

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

-- ============================================================
-- SECTION 2. 입학 기금 기준 규칙
-- ============================================================

CREATE TABLE IF NOT EXISTS fund_standard_rule (
  enroll_order INT NOT NULL,

  standard_amount INT NOT NULL DEFAULT 0
      COMMENT '만원 단위. 발전기금/건축기금 공통 기준액',

  PRIMARY KEY (enroll_order)

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

-- ============================================================
-- SECTION 3. 입학 기금 / 월별 청구·수납
-- ============================================================

CREATE TABLE IF NOT EXISTS fund (
    id BIGINT NOT NULL AUTO_INCREMENT,

    family_id BIGINT NULL,

    student_id BIGINT NULL,

    join_fee_paid INT DEFAULT 0,
    development_fee_paid INT DEFAULT 0,
    facility_fee_paid INT DEFAULT 0,

    refund_type VARCHAR(20) NULL,

    updated_at DATETIME DEFAULT CURRENT_TIMESTAMP,

    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,

    PRIMARY KEY (id),

    UNIQUE KEY uq_fund_student (
        student_id
    ),

    KEY idx_fund_family (
        family_id
    ),

    KEY idx_fund_refund_type (
        refund_type
    ),

    CONSTRAINT fk_fund_family
        FOREIGN KEY (family_id)
        REFERENCES family(id),

    CONSTRAINT fk_fund_student
        FOREIGN KEY (student_id)
        REFERENCES student(id)

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;


CREATE TABLE IF NOT EXISTS monthly_bill (
    id BIGINT NOT NULL AUTO_INCREMENT,

    year INT NULL,

    month INT NULL,

    created_at DATETIME DEFAULT CURRENT_TIMESTAMP,

    PRIMARY KEY (id),

    UNIQUE KEY uk_year_month
    (
        year,
        month
    )

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;


CREATE TABLE IF NOT EXISTS monthly_bill_item (
    id BIGINT NOT NULL AUTO_INCREMENT,

    bill_id BIGINT NULL,

    student_id BIGINT NULL,

    amount INT NULL,

    base_amount INT NULL
        COMMENT '할인 적용 전 기본 청구액',

    discount_amount INT NOT NULL DEFAULT 0
        COMMENT '할인액',

    memo VARCHAR(255) NULL,

    prorate_note VARCHAR(100) NULL
        COMMENT '일할계산 안내 문구',

    status VARCHAR(20)
        DEFAULT '미납',

    cancel_reason VARCHAR(255) NULL
        COMMENT '납부취소 사유',

    paid_at DATETIME NULL,

    PRIMARY KEY (id),

    KEY idx_bill (
        bill_id
    ),

    KEY idx_bill_student (
        student_id
    ),

    KEY idx_bill_status (
        status
    ),

    KEY idx_bill_student_status (
        bill_id,
        student_id,
        status
    ),

    CONSTRAINT fk_bill
        FOREIGN KEY (bill_id)
        REFERENCES monthly_bill(id)
        ON DELETE CASCADE,

    CONSTRAINT fk_bill_item_student
        FOREIGN KEY (student_id)
        REFERENCES student(id)
        ON DELETE CASCADE

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;


CREATE TABLE IF NOT EXISTS payment (
    id BIGINT NOT NULL AUTO_INCREMENT,

    student_id BIGINT NULL,

    bill_item_id BIGINT NULL
        COMMENT '청구항목 연결',

    amount INT NULL,

    paid_date DATETIME NULL,

    method VARCHAR(50) NULL,

    raw_text VARCHAR(255) NULL,

    PRIMARY KEY (id),

    KEY idx_payment_student (
        student_id
    ),

    KEY idx_payment_date (
        paid_date
    ),

    KEY idx_payment_bill_item (
        bill_item_id
    ),

    KEY idx_payment_student_date (
        student_id,
        paid_date
    ),

    CONSTRAINT fk_payment_student
        FOREIGN KEY (student_id)
        REFERENCES student(id)
        ON DELETE CASCADE,

    CONSTRAINT fk_payment_bill_item
        FOREIGN KEY (bill_item_id)
        REFERENCES monthly_bill_item(id)
        ON DELETE SET NULL

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

-- ============================================================
-- SECTION 4. 엑셀 업로드 이력
-- ============================================================

CREATE TABLE IF NOT EXISTS excel_import_log (
  id BIGINT NOT NULL AUTO_INCREMENT,

  import_type VARCHAR(30) NOT NULL,

  file_name VARCHAR(255) NULL,

  imported_rows INT NOT NULL DEFAULT 0,

  skipped_rows INT NOT NULL DEFAULT 0,

  error_detail TEXT NULL,

  created_by INT NULL,

  created_at DATETIME DEFAULT CURRENT_TIMESTAMP,

  PRIMARY KEY (id),

  KEY idx_import_type (
      import_type
  ),

  KEY idx_import_created_at (
      created_at
  ),

  CONSTRAINT fk_import_user
      FOREIGN KEY (created_by)
      REFERENCES users(id)
      ON DELETE SET NULL

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;


CREATE TABLE IF NOT EXISTS bank_transaction_staging (
  id BIGINT NOT NULL AUTO_INCREMENT,

  import_log_id BIGINT NULL,

  raw_depositor_name VARCHAR(100) NULL,

  raw_amount INT NULL,

  raw_text VARCHAR(255) NULL,

  matched_student_id BIGINT NULL,

  matched_bill_item_id BIGINT NULL,

  match_status VARCHAR(20)
      NOT NULL DEFAULT '미매칭',

  created_at DATETIME DEFAULT CURRENT_TIMESTAMP,

  PRIMARY KEY (id),

  KEY idx_stg_import (
      import_log_id
  ),

  KEY idx_match_status (
      match_status
  ),

  KEY idx_matched_student (
      matched_student_id
  ),

  KEY idx_matched_bill_item (
      matched_bill_item_id
  ),

  CONSTRAINT fk_stg_import
      FOREIGN KEY (import_log_id)
      REFERENCES excel_import_log(id)
      ON DELETE CASCADE,

  CONSTRAINT fk_stg_student
      FOREIGN KEY (matched_student_id)
      REFERENCES student(id)
      ON DELETE SET NULL,

  CONSTRAINT fk_stg_bill_item
      FOREIGN KEY (matched_bill_item_id)
      REFERENCES monthly_bill_item(id)
      ON DELETE SET NULL

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;