USE `seoulfreeschool`;
-- ============================================================
-- 05_vote.sql
-- ============================================================

-- =========================================================
-- votes
-- =========================================================

CREATE TABLE IF NOT EXISTS votes (
    id VARCHAR(64) PRIMARY KEY,

    title VARCHAR(50) NOT NULL,

    vote_date DATE NOT NULL,

    status ENUM(
        '준비',
        '개회',
        '투표중',
        '완료'
    ) NOT NULL DEFAULT '준비',

    created_at BIGINT UNSIGNED NOT NULL,

    updated_at DATETIME NOT NULL
        DEFAULT CURRENT_TIMESTAMP
        ON UPDATE CURRENT_TIMESTAMP

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

-- =========================================================
-- agendas
-- =========================================================

CREATE TABLE IF NOT EXISTS agendas (

    id VARCHAR(64) PRIMARY KEY,

    vote_id VARCHAR(64) NOT NULL,

    seq TINYINT UNSIGNED
        NOT NULL DEFAULT 0,

    text TEXT NOT NULL,

    parent_only TINYINT(1)
        NOT NULL DEFAULT 0,

    pro_votes INT UNSIGNED
        NOT NULL DEFAULT 0,

    con_votes INT UNSIGNED
        NOT NULL DEFAULT 0,

    abstain_votes INT UNSIGNED
        NOT NULL DEFAULT 0,

    CONSTRAINT fk_agenda_vote
        FOREIGN KEY (vote_id)
        REFERENCES votes(id)
        ON DELETE CASCADE,

    INDEX idx_agendas_vote (
        vote_id
    )

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

-- =========================================================
-- members
-- =========================================================

CREATE TABLE IF NOT EXISTS members (

    id VARCHAR(64) NOT NULL,

    vote_id VARCHAR(64) NOT NULL,

    index_num INT UNSIGNED NOT NULL,

    name VARCHAR(100) NOT NULL,

    group_name VARCHAR(50) NOT NULL,

    status ENUM(
        'absent',
        'present',
        'proxy'
    ) NOT NULL DEFAULT 'absent',

    verification_code CHAR(6),

    delegated_to VARCHAR(64),

    vote_record_self TINYINT(1)
        NOT NULL DEFAULT 0,

    vote_record_proxy TINYINT(1)
        NOT NULL DEFAULT 0,

    PRIMARY KEY (
        id,
        vote_id
    ),

    CONSTRAINT fk_member_vote
        FOREIGN KEY (vote_id)
        REFERENCES votes(id)
        ON DELETE CASCADE,

    INDEX idx_members_vote (
        vote_id
    ),

    INDEX idx_verification_code (
        verification_code
    )

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

-- =========================================================
-- members self reference
-- =========================================================

ALTER TABLE members
ADD CONSTRAINT fk_member_delegate
FOREIGN KEY (
    delegated_to,
    vote_id
)
REFERENCES members(
    id,
    vote_id
);

-- =========================================================
-- delegations
-- =========================================================

CREATE TABLE IF NOT EXISTS delegations (

    id BIGINT UNSIGNED
        AUTO_INCREMENT PRIMARY KEY,

    vote_id VARCHAR(64) NOT NULL,

    delegator_id VARCHAR(64) NOT NULL,

    proxy_id VARCHAR(64) NOT NULL,

    delegation_code CHAR(6)
        NOT NULL,

    created_at DATETIME
        NOT NULL DEFAULT CURRENT_TIMESTAMP,

    CONSTRAINT fk_deleg_vote
        FOREIGN KEY (vote_id)
        REFERENCES votes(id)
        ON DELETE CASCADE,

    CONSTRAINT fk_deleg_delegator
        FOREIGN KEY (
            delegator_id,
            vote_id
        )
        REFERENCES members(
            id,
            vote_id
        )
        ON DELETE CASCADE,

    CONSTRAINT fk_deleg_proxy
        FOREIGN KEY (
            proxy_id,
            vote_id
        )
        REFERENCES members(
            id,
            vote_id
        )
        ON DELETE CASCADE,

    UNIQUE KEY uq_delegation (
        vote_id,
        delegator_id,
        proxy_id
    ),

    INDEX idx_deleg_vote (
        vote_id
    ),

    INDEX idx_deleg_delegator (
        vote_id,
        delegator_id
    ),

    INDEX idx_deleg_proxy (
        vote_id,
        proxy_id
    )

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

-- =========================================================
-- vote_logs
-- =========================================================

CREATE TABLE IF NOT EXISTS vote_logs (

    id BIGINT UNSIGNED
       AUTO_INCREMENT PRIMARY KEY,

    vote_id VARCHAR(64)
       NOT NULL,

    member_id VARCHAR(64)
       NOT NULL,

    type ENUM(
       'self',
       'proxy'
    ) NOT NULL,

    ts BIGINT UNSIGNED
       NOT NULL,

    agenda_choices JSON,

    CONSTRAINT fk_log_vote
       FOREIGN KEY (vote_id)
       REFERENCES votes(id)
       ON DELETE CASCADE,

    CONSTRAINT fk_log_member
       FOREIGN KEY (
          member_id,
          vote_id
       )
       REFERENCES members(
          id,
          vote_id
       )
       ON DELETE CASCADE,

    UNIQUE KEY uq_vote_log (
        vote_id,
        member_id,
        type
    ),

    INDEX idx_logs_vote (
        vote_id
    ),

    INDEX idx_logs_member (
        vote_id,
        member_id
    )

) ENGINE=InnoDB
DEFAULT CHARSET=utf8mb4
COLLATE=utf8mb4_general_ci;

