-- ============================================================
-- 07_vote_procedures.sql
-- ============================================================

-- off-vote 저장 프로시저 (Stored Procedures) 모음
-- 실행: mysql -u root -p off_vote < procedures.sql
-- 전제: schema.sql 이 먼저 실행되어 있어야 합니다.
--
-- 이 파일은 backend/src/Repositories, backend/src/Services 에 흩어져 있던
-- 트랜잭션/집계/상태전이 로직을 DB 레이어(SP)로 이관한 것입니다.
-- MariaDB 10.6+ 필요 (JSON_TABLE 사용).
--
-- PHP 호출 시 주의사항:
--   - 각 SP는 필요한 경우 자체적으로 START TRANSACTION ~ COMMIT/ROLLBACK 을 수행하므로,
--     PHP 쪽에서 별도로 beginTransaction()을 호출하지 않습니다 (중첩 금지).
--   - SIGNAL SQLSTATE '45000' 으로 발생한 에러는 PHP 에서 PDOException 의
--     getMessage() 로 그대로 받을 수 있습니다 (MESSAGE_TEXT 가 곧 사용자 노출용 한국어 메시지).
--   - 여러 결과셋을 반환하는 SP(sp_vote_detail 등)는 PDOStatement::nextRowset() 으로 순회하세요.

DELIMITER $$

-- ============================================================
-- 0. 공통 함수: 참석률 계산
--    (QuorumService::statsFor / evaluateAutoOpen / canStartVoting 에서 공용으로 쓰이던 계산)
-- ============================================================
DROP FUNCTION IF EXISTS fn_vote_attendance_rate $$
CREATE FUNCTION fn_vote_attendance_rate(p_vote_id VARCHAR(64))
RETURNS DECIMAL(6,4)
READS SQL DATA
DETERMINISTIC
BEGIN
  DECLARE v_quorum INT DEFAULT 0;
  DECLARE v_attended INT DEFAULT 0;

  SELECT COUNT(*), SUM(status IN ('present','proxy'))
    INTO v_quorum, v_attended
    FROM members WHERE vote_id = p_vote_id;

  IF v_quorum = 0 THEN
    RETURN 0.0000;
  END IF;

  RETURN ROUND(v_attended / v_quorum, 4);
END $$


-- ============================================================
-- 1. 투표 통계 (VoteRepository::statsFor)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_stats $$
CREATE PROCEDURE sp_vote_stats(IN p_vote_id VARCHAR(64))
BEGIN
  SELECT
    COUNT(*)                                  AS quorum,
    COALESCE(SUM(status IN ('present','proxy')), 0) AS attended,
    COALESCE(SUM(status = 'proxy'), 0)        AS proxy,
    fn_vote_attendance_rate(p_vote_id)        AS attendanceRate,
    (SELECT COUNT(*) FROM vote_logs WHERE vote_id = p_vote_id) AS voters,
    IF(
      COALESCE(SUM(status IN ('present','proxy')), 0) = 0,
      0.0000,
      ROUND((SELECT COUNT(*) FROM vote_logs WHERE vote_id = p_vote_id)
            / SUM(status IN ('present','proxy')), 4)
    ) AS voteRate
  FROM members
  WHERE vote_id = p_vote_id;
END $$


-- ============================================================
-- 2. 투표 목록 + 통계 (VoteRepository::listSummary)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_list_summary $$
CREATE PROCEDURE sp_vote_list_summary()
BEGIN
  SELECT
    v.*,
    COALESCE(m.quorum, 0)        AS stat_quorum,
    COALESCE(m.attended, 0)      AS stat_attended,
    COALESCE(m.proxy_count, 0)   AS stat_proxy,
    fn_vote_attendance_rate(v.id) AS stat_attendanceRate,
    COALESCE(l.voters, 0)        AS stat_voters,
    IF(COALESCE(m.attended, 0) = 0, 0.0000,
       ROUND(COALESCE(l.voters, 0) / m.attended, 4))       AS stat_voteRate
  FROM votes v
  LEFT JOIN (
    SELECT vote_id, COUNT(*) AS quorum,
           SUM(status IN ('present','proxy')) AS attended,
           SUM(status = 'proxy') AS proxy_count
    FROM members GROUP BY vote_id
  ) m ON m.vote_id = v.id
  LEFT JOIN (
    SELECT vote_id, COUNT(*) AS voters FROM vote_logs GROUP BY vote_id
  ) l ON l.vote_id = v.id
  ORDER BY v.created_at DESC;
END $$


-- ============================================================
-- 3. 투표 상세 (VoteRepository::findDetail)
--    결과셋 4개: ① 투표+통계  ② 의안  ③ 회원  ④ 위임관계
--    PHP: $stmt->fetch(); $stmt->nextRowset(); ...
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_detail $$
CREATE PROCEDURE sp_vote_detail(IN p_vote_id VARCHAR(64))
BEGIN
  -- ① 투표 메타 + 통계
  SELECT
    v.*,
    COALESCE(m.quorum, 0)        AS stat_quorum,
    COALESCE(m.attended, 0)      AS stat_attended,
    COALESCE(m.proxy_count, 0)   AS stat_proxy,
    fn_vote_attendance_rate(v.id) AS stat_attendanceRate,
    COALESCE(l.voters, 0)        AS stat_voters,
    IF(COALESCE(m.attended, 0) = 0, 0.0000,
       ROUND(COALESCE(l.voters, 0) / m.attended, 4))       AS stat_voteRate
  FROM votes v
  LEFT JOIN (
    SELECT vote_id, COUNT(*) AS quorum,
           SUM(status IN ('present','proxy')) AS attended,
           SUM(status = 'proxy') AS proxy_count
    FROM members WHERE vote_id = p_vote_id GROUP BY vote_id
  ) m ON m.vote_id = v.id
  LEFT JOIN (
    SELECT vote_id, COUNT(*) AS voters FROM vote_logs WHERE vote_id = p_vote_id GROUP BY vote_id
  ) l ON l.vote_id = v.id
  WHERE v.id = p_vote_id;

  -- ② 의안
  SELECT * FROM agendas WHERE vote_id = p_vote_id ORDER BY seq ASC;

  -- ③ 회원
  SELECT * FROM members WHERE vote_id = p_vote_id ORDER BY index_num ASC;

  -- ④ 위임관계
  SELECT * FROM delegations WHERE vote_id = p_vote_id;
END $$


-- ============================================================
-- 4. 투표 생성 (VoteRepository::create)
--    p_agendas_json : [{"id":"...", "text":"...", "parentOnly":0|1}, ...]
--    p_members_json : [{"id":"...", "index":1, "name":"...", "group":"..."}, ...]
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_create $$
CREATE PROCEDURE sp_vote_create(
  IN p_vote_id     VARCHAR(64),
  IN p_title       VARCHAR(50),
  IN p_vote_date   DATE,
  IN p_created_at  BIGINT UNSIGNED,
  IN p_agendas_json  JSON,
  IN p_members_json  JSON
)
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  INSERT INTO votes (id, title, vote_date, status, created_at)
  VALUES (p_vote_id, p_title, p_vote_date, '준비', p_created_at);

  INSERT INTO agendas (id, vote_id, seq, text, parent_only)
  SELECT jt.id, p_vote_id, jt.seq, jt.text, jt.parent_only
  FROM JSON_TABLE(
    p_agendas_json, '$[*]'
    COLUMNS (
      seq         FOR ORDINALITY,
      id          VARCHAR(64)  PATH '$.id',
      text        TEXT         PATH '$.text',
      parent_only TINYINT(1)  PATH '$.parentOnly'
    )
  ) AS jt;
  -- seq 는 FOR ORDINALITY 가 1부터 시작하므로 0-base 로 보정
  UPDATE agendas SET seq = seq - 1 WHERE vote_id = p_vote_id;

  INSERT INTO members (id, vote_id, index_num, name, group_name, status)
  SELECT jt.id, p_vote_id, jt.idx, jt.name, jt.grp, 'absent'
  FROM JSON_TABLE(
    p_members_json, '$[*]'
    COLUMNS (
      id   VARCHAR(64)   PATH '$.id',
      idx  INT UNSIGNED PATH '$.index',
      name VARCHAR(100)  PATH '$.name',
      grp  VARCHAR(50)   PATH '$.group'
    )
  ) AS jt;

  COMMIT;
END $$


-- ============================================================
-- 5. 투표 메타 수정 (VoteRepository::updateMeta)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_update_meta $$
CREATE PROCEDURE sp_vote_update_meta(
  IN p_vote_id   VARCHAR(64),
  IN p_title     VARCHAR(50),
  IN p_vote_date DATE
)
BEGIN
  UPDATE votes SET title = p_title, vote_date = p_vote_date WHERE id = p_vote_id;
END $$


-- ============================================================
-- 6. 의안 upsert (VoteRepository::updateAgendas)
--    p_agendas_json : [{"id":"...", "text":"...", "parentOnly":0|1}, ...]  (id는 항상 포함되어야 함)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_update_agendas $$
CREATE PROCEDURE sp_vote_update_agendas(
  IN p_vote_id VARCHAR(64),
  IN p_agendas_json JSON
)
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  -- 새 목록에 없는 기존 의안 삭제 (목록이 비어 있으면 전부 삭제)
  DELETE a FROM agendas a
  LEFT JOIN JSON_TABLE(
    p_agendas_json, '$[*]' COLUMNS (id VARCHAR(64)  PATH '$.id')
  ) jt ON jt.id = a.id
  WHERE a.vote_id = p_vote_id AND jt.id IS NULL;

  INSERT INTO agendas (id, vote_id, seq, text, parent_only)
  SELECT jt.id, p_vote_id, jt.seq, jt.text, jt.parent_only
  FROM JSON_TABLE(
    p_agendas_json, '$[*]'
    COLUMNS (
      seq         FOR ORDINALITY,
      id          VARCHAR(64)  PATH '$.id',
      text        TEXT         PATH '$.text',
      parent_only TINYINT(1)  PATH '$.parentOnly'
    )
  ) AS jt
  ON DUPLICATE KEY UPDATE
    seq = VALUES(seq), text = VALUES(text), parent_only = VALUES(parent_only);

  UPDATE agendas SET seq = seq - 1 WHERE vote_id = p_vote_id;

  COMMIT;
END $$


-- ============================================================
-- 7. 투표중 -> 준비 되돌릴 때 집계/기록 초기화 (VoteRepository::resetVoteData)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_reset_data $$
CREATE PROCEDURE sp_vote_reset_data(IN p_vote_id VARCHAR(64))
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  UPDATE agendas SET pro_votes = 0, con_votes = 0, abstain_votes = 0 WHERE vote_id = p_vote_id;
  UPDATE members SET vote_record_self = 0, vote_record_proxy = 0 WHERE vote_id = p_vote_id;
  DELETE FROM vote_logs WHERE vote_id = p_vote_id;

  COMMIT;
END $$


-- ============================================================
-- 8. 투표 상태 전이 (VoteController::updateStatus 의 상태 머신 규칙 포함)
--    원본 규칙:
--      - 완료 상태에서는 변경 불가
--      - '투표중' 으로 갈 때, 이미 '개회' 가 아니라면 참석율 50% 이상이어야 함
--      - '준비' 로 돌아갈 수 있는 것은 '투표중' 상태에서만 가능하며, 이때 집계 초기화
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_change_status $$
CREATE PROCEDURE sp_vote_change_status(
  IN p_vote_id    VARCHAR(64),
  IN p_new_status ENUM('준비','개회','투표중','완료')
)
BEGIN
  DECLARE v_current ENUM('준비','개회','투표중','완료');

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  SELECT status INTO v_current FROM votes WHERE id = p_vote_id FOR UPDATE;

  IF v_current IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'VOTE_NOT_FOUND';
  END IF;

  IF v_current = '완료' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '이미 완료된 투표는 상태를 변경할 수 없습니다.';
  END IF;

  IF p_new_status = '투표중' AND v_current <> '개회' THEN
    IF fn_vote_attendance_rate(p_vote_id) < 0.5 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '참석율 50% 이상에서만 투표를 시작할 수 있습니다.';
    END IF;
  END IF;

  IF p_new_status = '준비' AND v_current <> '투표중' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '투표중 상태에서만 준비 상태로 전환할 수 있습니다.';
  END IF;

  IF p_new_status = '준비' AND v_current = '투표중' THEN
    UPDATE agendas SET pro_votes = 0, con_votes = 0, abstain_votes = 0 WHERE vote_id = p_vote_id;
    UPDATE members SET vote_record_self = 0, vote_record_proxy = 0 WHERE vote_id = p_vote_id;
    DELETE FROM vote_logs WHERE vote_id = p_vote_id;
  END IF;

  UPDATE votes SET status = p_new_status WHERE id = p_vote_id;

  COMMIT;
END $$


-- ============================================================
-- 9. 투표 삭제 (VoteRepository::delete) - FK ON DELETE CASCADE 로 하위 데이터 자동 삭제
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_delete;
CREATE PROCEDURE sp_vote_delete(
    IN p_vote_id VARCHAR(64)
)
BEGIN

    UPDATE members
       SET delegated_to = NULL
     WHERE vote_id = p_vote_id;

    DELETE
      FROM delegations
     WHERE vote_id = p_vote_id;

    DELETE
      FROM votes
     WHERE id = p_vote_id;

END$$


-- ============================================================
-- 10. 의안별 정족수 (QuorumService::agendaQuorum)
--     p_excluded_groups_json: parentOnly=1 일 때 제외할 그룹명 JSON 배열, 예: ["교사","특별회원"]
-- ============================================================
DROP PROCEDURE IF EXISTS sp_agenda_quorum $$
CREATE PROCEDURE sp_agenda_quorum(
  IN p_vote_id VARCHAR(64),
  IN p_parent_only TINYINT(1),
  IN p_excluded_groups_json JSON
)
BEGIN
  DECLARE v_count INT DEFAULT 0;

  IF p_parent_only = 1 AND p_excluded_groups_json IS NOT NULL AND JSON_LENGTH(p_excluded_groups_json) > 0 THEN
    SELECT COUNT(*) INTO v_count
    FROM members m
    LEFT JOIN JSON_TABLE(
      p_excluded_groups_json, '$[*]' COLUMNS (grp VARCHAR(50)  PATH '$')
    ) jt ON jt.grp = m.group_name
    WHERE m.vote_id = p_vote_id
      AND m.status IN ('present','proxy')
      AND jt.grp IS NULL;
  ELSE
    SELECT COUNT(*) INTO v_count
    FROM members
    WHERE vote_id = p_vote_id AND status IN ('present','proxy');
  END IF;

  SELECT v_count AS quorum;
END $$


-- ============================================================
-- 11. 참석 상태 변경 + 위임 연쇄 정리 + 자동 개회 판정
--     (MemberRepository::updateAttendance + QuorumService::evaluateAutoOpen 통합)
--     p_status가 'present'인 경우 인증코드를 SP 내부에서 발급하여 OUT으로 반환한다.
-- ============================================================
DROP PROCEDURE IF EXISTS sp_member_update_attendance $$
CREATE PROCEDURE sp_member_update_attendance(
  IN  p_vote_id VARCHAR(64),
  IN  p_member_id VARCHAR(64),
  IN  p_status ENUM('absent','present','proxy'),
  OUT p_verification_code CHAR(6)
)
BEGIN
  DECLARE v_delegated_to VARCHAR(64);
  DECLARE v_found INT DEFAULT 0;
  DECLARE v_remain INT DEFAULT 0;
  DECLARE v_done INT DEFAULT 0;
  DECLARE v_delegator_id VARCHAR(64);

  -- 이 회원에게 위임한 회원들을 순회하기 위한 커서
  DECLARE cur_proxied CURSOR FOR
    SELECT delegator_id FROM delegations WHERE vote_id = p_vote_id AND proxy_id = p_member_id;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  SELECT delegated_to, 1 INTO v_delegated_to, v_found
  FROM members WHERE id = p_member_id AND vote_id = p_vote_id
  FOR UPDATE;

  IF v_found = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'MEMBER_NOT_FOUND';
  END IF;

  SET p_verification_code = IF(
    p_status = 'present',
    LPAD(FLOOR(RAND() * 1000000), 6, '0'),
    NULL
  );

  UPDATE members
  SET status = p_status, verification_code = p_verification_code
  WHERE id = p_member_id AND vote_id = p_vote_id;

  IF p_status = 'absent' THEN
    -- (a) 이 회원이 수임자였던 경우: 위임자들을 모두 해제 + 결석 처리
    OPEN cur_proxied;
    read_loop: LOOP
      FETCH cur_proxied INTO v_delegator_id;
      IF v_done = 1 THEN
        LEAVE read_loop;
      END IF;
      UPDATE members SET delegated_to = NULL, status = 'absent'
      WHERE id = v_delegator_id AND vote_id = p_vote_id;
    END LOOP;
    CLOSE cur_proxied;

    DELETE FROM delegations WHERE vote_id = p_vote_id AND proxy_id = p_member_id;

    -- (b) 이 회원이 위임자였던 경우: 본인 위임 해제 + 수임자 잔여 위임 확인
    IF v_delegated_to IS NOT NULL THEN
      DELETE FROM delegations WHERE vote_id = p_vote_id AND delegator_id = p_member_id;
      UPDATE members SET delegated_to = NULL WHERE id = p_member_id AND vote_id = p_vote_id;

      SELECT COUNT(*) INTO v_remain
      FROM delegations WHERE vote_id = p_vote_id AND proxy_id = v_delegated_to;

      IF v_remain = 0 THEN
        UPDATE members SET status = 'absent'
        WHERE id = v_delegated_to AND vote_id = p_vote_id AND status = 'proxy';
      END IF;
    END IF;
  END IF;

  -- 참석률 변화에 따른 자동 개회 판정 (원본 QuorumService::evaluateAutoOpen)
  IF (SELECT status FROM votes WHERE id = p_vote_id) = '준비'
     AND fn_vote_attendance_rate(p_vote_id) >= 0.5 THEN
    UPDATE votes SET status = '개회' WHERE id = p_vote_id;
  END IF;

  COMMIT;
END $$


-- ============================================================
-- 12. 회원 상태 초기화 (MemberRepository::resetStatus)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_member_reset_status $$
CREATE PROCEDURE sp_member_reset_status(
  IN p_vote_id VARCHAR(64),
  IN p_member_id VARCHAR(64)
)
BEGIN
  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  UPDATE members
  SET status = 'absent', verification_code = NULL,
      delegated_to = NULL, vote_record_self = 0, vote_record_proxy = 0
  WHERE id = p_member_id AND vote_id = p_vote_id;

  DELETE FROM delegations
  WHERE vote_id = p_vote_id AND (delegator_id = p_member_id OR proxy_id = p_member_id);

  COMMIT;
END $$


-- ============================================================
-- 13. 회원 대량 등록 (MemberRepository::bulkInsert)
--     p_members_json : [{"id":"...", "index":1, "name":"...", "group":"..."}, ...]
-- ============================================================
DROP PROCEDURE IF EXISTS sp_member_bulk_insert $$
CREATE PROCEDURE sp_member_bulk_insert(
  IN p_vote_id VARCHAR(64),
  IN p_members_json JSON
)
BEGIN
  INSERT INTO members (id, vote_id, index_num, name, group_name, status)
  SELECT jt.id, p_vote_id, jt.idx, jt.name, jt.grp, 'absent'
  FROM JSON_TABLE(
    p_members_json, '$[*]'
    COLUMNS (
      id   VARCHAR(64)   PATH '$.id',
      idx  INT UNSIGNED PATH '$.index',
      name VARCHAR(100)  PATH '$.name',
      grp  VARCHAR(50)   PATH '$.group'
    )
  ) AS jt;
END $$


-- ============================================================
-- 14. 위임 등록 (DelegationService::assign + MemberRepository::assignDelegation 통합)
--     검증 규칙까지 포함하여 DB 레벨에서 원자적으로 처리.
--     위임코드는 SP 내부에서 발급하여 OUT 으로 반환한다.
-- ============================================================
DROP PROCEDURE IF EXISTS sp_delegation_assign $$
CREATE PROCEDURE sp_delegation_assign(
  IN  p_vote_id VARCHAR(64),
  IN  p_delegator_id VARCHAR(64),
  IN  p_proxy_id VARCHAR(64),
  OUT p_delegation_code CHAR(6)
)
BEGIN
  DECLARE v_delegator_status ENUM('absent','present','proxy');
  DECLARE v_delegator_delegated_to VARCHAR(64);
  DECLARE v_proxy_status ENUM('absent','present','proxy');
  DECLARE v_delegator_found INT DEFAULT 0;
  DECLARE v_proxy_found INT DEFAULT 0;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  IF p_delegator_id = p_proxy_id THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '본인에게는 위임할 수 없습니다.';
  END IF;

  START TRANSACTION;

  SELECT status, delegated_to, 1 INTO v_delegator_status, v_delegator_delegated_to, v_delegator_found
  FROM members WHERE id = p_delegator_id AND vote_id = p_vote_id FOR UPDATE;

  SELECT status, 1 INTO v_proxy_status, v_proxy_found
  FROM members WHERE id = p_proxy_id AND vote_id = p_vote_id FOR UPDATE;

  IF v_delegator_found = 0 OR v_proxy_found = 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '위임자 또는 수임자를 찾을 수 없습니다.';
  END IF;

  IF v_delegator_status = 'absent' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '참석 상태가 아닌 회원은 위임할 수 없습니다.';
  END IF;

  IF v_delegator_delegated_to IS NOT NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '이미 다른 회원에게 위임한 회원입니다. 먼저 기존 위임을 해제하세요.';
  END IF;

  IF v_proxy_status = 'absent' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '수임자는 참석 상태여야 합니다.';
  END IF;

  SET p_delegation_code = LPAD(FLOOR(RAND() * 1000000), 6, '0');

  INSERT INTO delegations (vote_id, delegator_id, proxy_id, delegation_code)
  VALUES (p_vote_id, p_delegator_id, p_proxy_id, p_delegation_code);

  UPDATE members SET status = 'proxy' WHERE id = p_proxy_id AND vote_id = p_vote_id;

  UPDATE members
  SET delegated_to = p_proxy_id,
      status = IF(status <> 'present', 'present', status)
  WHERE id = p_delegator_id AND vote_id = p_vote_id;

  COMMIT;
END $$


-- ============================================================
-- 15. 위임 해제 (MemberRepository::removeDelegation)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_delegation_remove $$
CREATE PROCEDURE sp_delegation_remove(
  IN p_vote_id VARCHAR(64),
  IN p_delegation_id BIGINT UNSIGNED
)
BEGIN
  DECLARE v_delegator_id VARCHAR(64);
  DECLARE v_proxy_id VARCHAR(64);
  DECLARE v_found INT DEFAULT 0;
  DECLARE v_remain INT DEFAULT 0;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  START TRANSACTION;

  SELECT delegator_id, proxy_id, 1 INTO v_delegator_id, v_proxy_id, v_found
  FROM delegations WHERE id = p_delegation_id AND vote_id = p_vote_id;

  IF v_found = 0 THEN
    -- 원본 PHP 로직과 동일하게 대상이 없으면 조용히 종료
    COMMIT;
  ELSE
    DELETE FROM delegations WHERE id = p_delegation_id;

    UPDATE members SET delegated_to = NULL, status = 'present'
    WHERE id = v_delegator_id AND vote_id = p_vote_id;

    SELECT COUNT(*) INTO v_remain
    FROM delegations WHERE vote_id = p_vote_id AND proxy_id = v_proxy_id;

    IF v_remain = 0 THEN
      UPDATE members SET status = 'absent'
      WHERE id = v_proxy_id AND vote_id = p_vote_id AND status = 'proxy';
    END IF;

    COMMIT;
  END IF;
END $$


-- ============================================================
-- 16. 투표 제출 (VoteSubmitService::submit)
--     - 중복 투표는 vote_logs UNIQUE(vote_id, member_id, type) 로 방지
--     - p_agenda_choices_json : {"agendaId1":"pro","agendaId2":"con", ...}
--     - 이미 투표한 경우 SIGNAL 'ALREADY_VOTED' (동시성 경합으로 인한 UNIQUE 위반도 동일하게 처리)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_submit $$
CREATE PROCEDURE sp_vote_submit(
  IN p_vote_id VARCHAR(64),
  IN p_member_id VARCHAR(64),
  IN p_type ENUM('self','proxy'),
  IN p_agenda_choices_json JSON,
  IN p_delegator_id VARCHAR(64)  -- NULL 가능
)
BEGIN
  DECLARE v_log_member_id VARCHAR(64);
  DECLARE v_exists INT DEFAULT 0;
  DECLARE v_ts BIGINT UNSIGNED;
  DECLARE v_keys JSON;
  DECLARE v_len INT DEFAULT 0;
  DECLARE v_i INT DEFAULT 0;
  DECLARE v_agenda_id VARCHAR(64);
  DECLARE v_choice VARCHAR(10);

  DECLARE EXIT HANDLER FOR 1062  -- ER_DUP_ENTRY: 동시 요청 경합으로 인한 중복 투표
  BEGIN
    ROLLBACK;
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'ALREADY_VOTED';
  END;

  DECLARE EXIT HANDLER FOR SQLEXCEPTION
  BEGIN
    ROLLBACK;
    RESIGNAL;
  END;

  SET v_log_member_id = COALESCE(p_delegator_id, p_member_id);

  START TRANSACTION;

  SELECT COUNT(*) INTO v_exists
  FROM vote_logs
  WHERE vote_id = p_vote_id AND member_id = v_log_member_id AND type = p_type
  FOR UPDATE;

  IF v_exists > 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'ALREADY_VOTED';
  END IF;

  SET v_keys = JSON_KEYS(p_agenda_choices_json);
  SET v_len = JSON_LENGTH(v_keys);

  WHILE v_i < v_len DO
    SET v_agenda_id = JSON_UNQUOTE(JSON_EXTRACT(v_keys, CONCAT('$[', v_i, ']')));
    SET v_choice = JSON_UNQUOTE(JSON_EXTRACT(p_agenda_choices_json, CONCAT('$."', v_agenda_id, '"')));

    IF v_choice = 'pro' THEN
      UPDATE agendas SET pro_votes = pro_votes + 1 WHERE id = v_agenda_id AND vote_id = p_vote_id;
    ELSEIF v_choice = 'con' THEN
      UPDATE agendas SET con_votes = con_votes + 1 WHERE id = v_agenda_id AND vote_id = p_vote_id;
    ELSEIF v_choice = 'abstain' THEN
      UPDATE agendas SET abstain_votes = abstain_votes + 1 WHERE id = v_agenda_id AND vote_id = p_vote_id;
    END IF;

    SET v_i = v_i + 1;
  END WHILE;

  SET v_ts = ROUND(UNIX_TIMESTAMP(CURTIME(3)) * 1000);

  INSERT INTO vote_logs (vote_id, member_id, type, ts, agenda_choices)
  VALUES (p_vote_id, v_log_member_id, p_type, v_ts, p_agenda_choices_json);

  IF p_delegator_id IS NOT NULL THEN
    UPDATE members SET vote_record_proxy = 1 WHERE id = p_delegator_id AND vote_id = p_vote_id;
  ELSEIF p_type = 'self' THEN
    UPDATE members SET vote_record_self = 1 WHERE id = p_member_id AND vote_id = p_vote_id;
  ELSE
    UPDATE members SET vote_record_proxy = 1 WHERE id = p_member_id AND vote_id = p_vote_id;
  END IF;

  COMMIT;
END $$


-- ============================================================
-- 17. 투표 기록 목록 (VoteLogRepository::listByVote)
-- ============================================================
DROP PROCEDURE IF EXISTS sp_vote_logs_list $$
CREATE PROCEDURE sp_vote_logs_list(IN p_vote_id VARCHAR(64))
BEGIN
  SELECT * FROM vote_logs WHERE vote_id = p_vote_id ORDER BY ts DESC;
END $$

DELIMITER ;
