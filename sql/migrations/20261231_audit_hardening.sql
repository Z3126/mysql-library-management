/* =============================================================================
   图书管理系统 · 旧结构库保留数据升级脚本（一次性迁移，执行前备份）
   适用来源：上一版 main 的结构（role 含装饰性权限列，user 含口令哈希/证件号/手机号，
             book 无 is_archived，book_borrow 无 active_key / 唯一活跃借阅索引）。

   用法（先选中目标库，脚本不会自行 USE 或删除数据库）：
     mysql --default-character-set=utf8mb4 --database=books < sql/migrations/20261231_audit_hardening.sql
     python tools/db_runner.py init        # 迁移完成后重载当前视图/函数/过程/触发器

   脚本先移除旧视图、触发器、函数、存储过程（它们可能引用旧列或旧语义），再：
     1) 删除 role.permission；删除 user.password / user.id_card / user.phone（列存在才删）；
     2) 给 book 增加 is_archived（默认 0）与 chk_book_archived CHECK；
     3) 预检同一用户同一图书是否存在多条未还/遗失记录，以及 book.total 是否小于已遗失记录数，
        任一不满足在改动数据前用 SIGNAL 中止（SQLSTATE 45000）；
     4) 给 book_borrow 增加生成列 active_key 与唯一索引 uk_borrow_active；
     5) 把历史应还日期统一为 borrow_date + 30 天（与新借期约束一致）；
     6) 按每本书的历史已遗失记录数补扣 book.total（新遗失触发器对旧数据等价补账；stock 不变）。
   数据修复只在 active_key 列首次添加时执行一次，重复运行不会重复扣减 total。
   本脚本使用 DELIMITER，适合通过 mysql / mariadb 命令行客户端执行，不通过 db_runner 拼接。
   ============================================================================= */

SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

/* ---------- 先移除旧的程序对象，避免改列/改数据时被旧定义阻塞 ---------- */
DROP VIEW IF EXISTS `v_demo_temp`;
DROP VIEW IF EXISTS `v_classify_assets`;
DROP VIEW IF EXISTS `v_overdue_records`;
DROP VIEW IF EXISTS `v_top_reader`;
DROP VIEW IF EXISTS `v_book_hot`;
DROP VIEW IF EXISTS `v_user_borrow_stats`;
DROP VIEW IF EXISTS `v_borrow_info`;
DROP VIEW IF EXISTS `v_user_safe_info`;
DROP VIEW IF EXISTS `user_info_view`;
DROP VIEW IF EXISTS `user_book_borrow_view`;
DROP VIEW IF EXISTS `user_book_return_view`;

DROP TRIGGER IF EXISTS `trg_before_borrow_check`;
DROP TRIGGER IF EXISTS `trg_auto_borrow`;
DROP TRIGGER IF EXISTS `trg_borrow_status_guard`;
DROP TRIGGER IF EXISTS `trg_borrow_delete_guard`;
DROP TRIGGER IF EXISTS `trg_before_return_check`;
DROP TRIGGER IF EXISTS `trg_auto_return`;
DROP TRIGGER IF EXISTS `trg_before_lose_check`;
DROP TRIGGER IF EXISTS `trg_auto_lose`;
DROP TRIGGER IF EXISTS `trg_update_price_log`;

DROP FUNCTION IF EXISTS `f_calc_fine`;
DROP FUNCTION IF EXISTS `f_calc_deposit`;
DROP FUNCTION IF EXISTS `f_get_borrow_count`;
DROP FUNCTION IF EXISTS `f_is_overdue`;
DROP PROCEDURE IF EXISTS `p_generate_report`;
DROP PROCEDURE IF EXISTS `p_overdue_users`;
DROP PROCEDURE IF EXISTS `p_top_reader_report`;
DROP PROCEDURE IF EXISTS `p_book_lose_report`;
DROP PROCEDURE IF EXISTS `p_borrow_transaction`;
DROP PROCEDURE IF EXISTS `p_archive_book`;

DELIMITER $$
DROP PROCEDURE IF EXISTS `p_migrate_20261231_audit_hardening`$$
CREATE PROCEDURE `p_migrate_20261231_audit_hardening`()
BEGIN
  DECLARE v_schema VARCHAR(64) DEFAULT DATABASE();
  DECLARE v_count INT DEFAULT 0;
  DECLARE v_sql TEXT;
  DECLARE v_fresh TINYINT DEFAULT 0;

  IF v_schema IS NULL OR v_schema = '' THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '迁移中止：未选择目标数据库（请用 mysql --database=books 执行）';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM information_schema.TABLES WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'book') THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '迁移中止：目标数据库缺少 book 表，不是预期的图书库';
  END IF;

  /* 1) role.permission */
  IF EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'role' AND COLUMN_NAME = 'permission') THEN
    SET v_sql = 'ALTER TABLE `role` DROP COLUMN `permission`';
    PREPARE stmt FROM v_sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
  END IF;

  /* 2) user.password / id_card / phone */
  IF EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'user' AND COLUMN_NAME = 'password') THEN
    SET v_sql = 'ALTER TABLE `user` DROP COLUMN `password`';
    PREPARE stmt FROM v_sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'user' AND COLUMN_NAME = 'id_card') THEN
    SET v_sql = 'ALTER TABLE `user` DROP COLUMN `id_card`';
    PREPARE stmt FROM v_sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
  END IF;
  IF EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'user' AND COLUMN_NAME = 'phone') THEN
    SET v_sql = 'ALTER TABLE `user` DROP COLUMN `phone`';
    PREPARE stmt FROM v_sql; EXECUTE stmt; DEALLOCATE PREPARE stmt;
  END IF;

  /* 3) book.is_archived 与 CHECK（列与约束分开判断，允许从部分完成状态继续） */
  IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'book' AND COLUMN_NAME = 'is_archived') THEN
    ALTER TABLE `book`
      ADD COLUMN `is_archived` TINYINT NOT NULL DEFAULT 0 COMMENT '归档标记 0在架 1已归档(软删除)' AFTER `isbn`;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.TABLE_CONSTRAINTS
    WHERE CONSTRAINT_SCHEMA = v_schema AND TABLE_NAME = 'book'
      AND CONSTRAINT_NAME = 'chk_book_archived' AND CONSTRAINT_TYPE = 'CHECK'
  ) THEN
    ALTER TABLE `book` ADD CONSTRAINT `chk_book_archived` CHECK (`is_archived` IN (0, 1));
  END IF;

  /* 4) book_borrow.active_key：先预检，再加生成列；数据修复只在首次添加列时做一次 */
  IF NOT EXISTS (SELECT 1 FROM information_schema.COLUMNS WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'book_borrow' AND COLUMN_NAME = 'active_key') THEN
    SELECT COUNT(*) INTO v_count FROM (
      SELECT 1 FROM `book_borrow`
      WHERE `borrow_status` IN (0, 2)
      GROUP BY `user_id`, `book_id` HAVING COUNT(*) > 1
    ) AS d;
    IF v_count > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '迁移中止：存在同一用户同一图书多条未还/遗失记录，请先人工处理后再迁移';
    END IF;

    SELECT COUNT(*) INTO v_count FROM (
      SELECT bb.`book_id`
      FROM `book_borrow` bb JOIN `book` b ON b.`book_id` = bb.`book_id`
      WHERE bb.`borrow_status` = 2
      GROUP BY bb.`book_id`, b.`total` HAVING COUNT(*) > b.`total`
    ) AS d;
    IF v_count > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '迁移中止：存在 book.total 小于已遗失记录数的图书，请先人工核对馆藏数量后再迁移';
    END IF;

    ALTER TABLE `book_borrow`
      ADD COLUMN `active_key` TINYINT GENERATED ALWAYS AS (IF(`borrow_status` IN (0, 2), 1, NULL)) STORED
      COMMENT '活跃借阅标记：未还/遗失为1，已还为NULL，用于唯一约束' AFTER `remark`;
    SET v_fresh = 1;
  END IF;

  /* 5) 唯一活跃借阅索引（缺失即补建，同时再次预检重复） */
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.STATISTICS
    WHERE TABLE_SCHEMA = v_schema AND TABLE_NAME = 'book_borrow' AND INDEX_NAME = 'uk_borrow_active'
  ) THEN
    SELECT COUNT(*) INTO v_count FROM (
      SELECT 1 FROM `book_borrow`
      WHERE `borrow_status` IN (0, 2)
      GROUP BY `user_id`, `book_id` HAVING COUNT(*) > 1
    ) AS d;
    IF v_count > 0 THEN
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '迁移中止：存在同一用户同一图书多条未还/遗失记录，无法创建唯一活跃借阅索引';
    END IF;
    ALTER TABLE `book_borrow`
      ADD UNIQUE KEY `uk_borrow_active` (`user_id`, `book_id`, `active_key`);
  END IF;

  IF v_fresh = 1 THEN
    /* 6) 历史借期统一为 30 天 */
    UPDATE `book_borrow`
       SET `due_date` = DATE_ADD(`borrow_date`, INTERVAL 30 DAY)
     WHERE `due_date` <> DATE_ADD(`borrow_date`, INTERVAL 30 DAY);

    /* 7) 历史已遗失记录补扣 total（每本书减一次遗失数；预检已保证不下溢） */
    UPDATE `book` b
      JOIN (
        SELECT `book_id`, COUNT(*) AS lost_count
          FROM `book_borrow`
         WHERE `borrow_status` = 2
         GROUP BY `book_id`
      ) l ON l.`book_id` = b.`book_id`
       SET b.`total` = b.`total` - l.`lost_count`;
  END IF;
END$$
DELIMITER ;

CALL `p_migrate_20261231_audit_hardening`();
DROP PROCEDURE `p_migrate_20261231_audit_hardening`;

SELECT '迁移完成：旧列已移除，归档列/CHECK、活跃借阅生成列与唯一索引已就绪；请运行 python tools/db_runner.py init 重载当前程序对象' AS migration_status;
