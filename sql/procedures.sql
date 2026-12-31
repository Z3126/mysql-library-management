/* =============================================================================
   图书管理系统 · 存储过程（6 个）
   1–4 为只读游标报表；5 为借书步骤；6 为图书软删除（归档）步骤。
   全部显式 DEFINER=CURRENT_USER + SQL SECURITY INVOKER：以调用者身份执行并做权限检查，
   调用者需要底层表的 SELECT/INSERT/UPDATE 权限、本过程的 EXECUTE 权限，
   以及过程内部调用到的其他函数（如 f_calc_fine）的 EXECUTE 权限。
   所有过程都不包含 START TRANSACTION / COMMIT / ROLLBACK，事务由调用方掌控。
   DROP PROCEDURE IF EXISTS 后重建，不影响表中数据。
   ============================================================================= */

SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

USE `books`;

DELIMITER $$

/* 1. 分类资产报表：游标逐行读取分类，只统计该分类的直属图书（不重复累加子分类图书），
      与 v_classify_assets 口径一致：排除已归档图书；种类数按 book_id 计数；只读。 */
DROP PROCEDURE IF EXISTS `p_generate_report`$$
CREATE DEFINER=CURRENT_USER PROCEDURE `p_generate_report`()
SQL SECURITY INVOKER
BEGIN
  DECLARE v_done INT DEFAULT 0;
  DECLARE v_id INT; DECLARE v_name VARCHAR(50);
  DECLARE v_kinds INT DEFAULT 0; DECLARE v_assets DECIMAL(12,2) DEFAULT 0.00;
  DECLARE cur CURSOR FOR SELECT classify_id, classify_name FROM `book_classify` ORDER BY classify_id;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

  SELECT '========== 图书分类资产报表 ==========' AS report_title;
  OPEN cur;
  read_loop: LOOP
    FETCH cur INTO v_id, v_name;
    IF v_done = 1 THEN
      LEAVE read_loop;
    END IF;
    SELECT COUNT(*), IFNULL(SUM(price * stock), 0.00) INTO v_kinds, v_assets
    FROM `book`
    WHERE classify_id = v_id
      AND is_archived = 0;
    SELECT CONCAT('分类：', v_name, ' | 种类数：', v_kinds, ' | 总资产：￥', FORMAT(v_assets, 2)) AS report_line;
  END LOOP;
  CLOSE cur;
  SELECT '============== 报表结束 ==============' AS report_title;
END$$

/* 2. 未还图书的滞纳金清单：按当前日期估算（仅列出已产生滞纳金的借阅） */
DROP PROCEDURE IF EXISTS `p_overdue_users`$$
CREATE DEFINER=CURRENT_USER PROCEDURE `p_overdue_users`()
SQL SECURITY INVOKER
BEGIN
  DECLARE v_done INT DEFAULT 0;
  DECLARE v_bid INT; DECLARE v_uname VARCHAR(30); DECLARE v_bname VARCHAR(100);
  DECLARE v_bdate DATE; DECLARE v_rdate DATE; DECLARE v_fine DECIMAL(10,2);
  DECLARE cur CURSOR FOR
    SELECT b.borrow_id, u.user_name, k.book_name, b.borrow_date, b.due_date
    FROM `book_borrow` b
    JOIN `user` u ON b.user_id = u.user_id
    JOIN `book` k ON b.book_id = k.book_id
    WHERE b.borrow_status = 0
    ORDER BY b.borrow_id;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

  OPEN cur;
  read_loop: LOOP
    FETCH cur INTO v_bid, v_uname, v_bname, v_bdate, v_rdate;
    IF v_done = 1 THEN
      LEAVE read_loop;
    END IF;
    SET v_fine = f_calc_fine(v_bdate, NULL);
    IF v_fine > 0 THEN
      SELECT CONCAT('借阅号：', v_bid, ' | 读者：', v_uname, ' | 图书：', v_bname,
                    ' | 应还：', v_rdate, ' | 滞纳金：￥', FORMAT(v_fine,2)) AS report_line;
    END IF;
  END LOOP;
  CLOSE cur;
END$$

/* 3. 借阅次数 Top 3 榜单：按 v_top_reader 的 DENSE_RANK 名次输出；
      并列名次显示相同的“第 N 名”，同一名次内按 user_id 升序，不再用 LIMIT 任意截断。 */
DROP PROCEDURE IF EXISTS `p_top_reader_report`$$
CREATE DEFINER=CURRENT_USER PROCEDURE `p_top_reader_report`()
SQL SECURITY INVOKER
BEGIN
  DECLARE v_done INT DEFAULT 0;
  DECLARE v_rank_no INT DEFAULT NULL;
  DECLARE v_name VARCHAR(30); DECLARE v_cnt INT;
  DECLARE cur CURSOR FOR
    SELECT user_name, borrow_count, rank_no FROM `v_top_reader`
    ORDER BY rank_no, user_id ASC;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

  SELECT '===== 读者借阅排行榜 Top3 =====' AS report_title;
  OPEN cur;
  read_loop: LOOP
    FETCH cur INTO v_name, v_cnt, v_rank_no;
    IF v_done = 1 THEN
      LEAVE read_loop;
    END IF;
    SELECT CONCAT('第', v_rank_no, '名 | 姓名：', v_name, ' | 借阅次数：', v_cnt) AS report_line;
  END LOOP;
  CLOSE cur;
END$$

/* 4. 遗失赔偿清单 */
DROP PROCEDURE IF EXISTS `p_book_lose_report`$$
CREATE DEFINER=CURRENT_USER PROCEDURE `p_book_lose_report`()
SQL SECURITY INVOKER
BEGIN
  DECLARE v_done INT DEFAULT 0;
  DECLARE v_lid INT; DECLARE v_uname VARCHAR(30); DECLARE v_bname VARCHAR(100);
  DECLARE v_price DECIMAL(10,2); DECLARE v_comp DECIMAL(10,2); DECLARE v_date DATE;
  DECLARE cur CURSOR FOR
    SELECT l.lose_id, u.user_name, k.book_name, k.price, l.compensate, l.lose_date
    FROM `book_lose` l
    JOIN `book_borrow` b ON l.borrow_id = b.borrow_id
    JOIN `user` u ON b.user_id = u.user_id
    JOIN `book` k ON b.book_id = k.book_id
    ORDER BY l.lose_id;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

  SELECT '========== 图书遗失赔偿报表 ==========' AS report_title;
  OPEN cur;
  read_loop: LOOP
    FETCH cur INTO v_lid, v_uname, v_bname, v_price, v_comp, v_date;
    IF v_done = 1 THEN
      LEAVE read_loop;
    END IF;
    SELECT CONCAT('遗失号：', v_lid, ' | 读者：', v_uname, ' | 图书：', v_bname,
                  ' | 定价：￥', FORMAT(v_price,2), ' | 赔偿金额：￥', FORMAT(v_comp,2),
                  ' | 登记日期：', v_date) AS report_line;
  END LOOP;
  CLOSE cur;
END$$

/* 5. 借书步骤（不含事务控制）：事务由调用方掌控。
      过程对目标图书加行锁并读取库存与归档标记，校验后写入借阅记录（由触发器扣减库存）。
      过程内没有 START TRANSACTION / COMMIT / ROLLBACK，不会提交或回滚调用方已有的事务。

      调用方必须这样调用（详细示例见 examples/borrow_transaction_demo.py）：
        START TRANSACTION;
        CALL p_borrow_transaction(1, 1, @msg);
        SELECT @msg;
        -- 如果 @msg 以“借阅成功”开头则 COMMIT，否则 ROLLBACK：
        COMMIT;   -- 或 ROLLBACK;

      出现 SQL 异常时由 CONTINUE HANDLER 记录 MESSAGE_TEXT，把 “借阅失败：…（book_id=…）” 写入 p_msg
      并提前返回；失败语句本身由数据库回滚，调用方收到失败消息后执行 ROLLBACK（同时释放行锁）。 */
DROP PROCEDURE IF EXISTS `p_borrow_transaction`$$
CREATE DEFINER=CURRENT_USER PROCEDURE `p_borrow_transaction`(IN p_user_id INT, IN p_book_id INT, OUT p_msg VARCHAR(200))
SQL SECURITY INVOKER
proc: BEGIN
  DECLARE v_stock INT DEFAULT NULL;
  DECLARE v_archived TINYINT DEFAULT 0;
  DECLARE v_error VARCHAR(512) DEFAULT '';
  DECLARE v_failed BOOLEAN DEFAULT FALSE;
  DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_error = MESSAGE_TEXT;
    SET v_failed = TRUE;
  END;

  SELECT `stock`, `is_archived` INTO v_stock, v_archived
  FROM `book` WHERE `book_id` = p_book_id FOR UPDATE;
  IF v_stock IS NULL THEN
    SET p_msg = CONCAT('借阅失败：图书不存在（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;
  IF v_archived = 1 THEN
    SET p_msg = CONCAT('借阅失败：图书已归档（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;
  IF v_stock < 1 THEN
    SET p_msg = CONCAT('借阅失败：库存不足（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;
  INSERT INTO `book_borrow`(`user_id`,`book_id`,`borrow_date`,`due_date`,`borrow_status`,`remark`)
  VALUES (p_user_id, p_book_id, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 30 DAY), 0, '过程借出');
  IF v_failed THEN
    SET p_msg = LEFT(CONCAT('借阅失败：', v_error, '（book_id=', p_book_id, '）'), 200);
    LEAVE proc;
  END IF;
  SET p_msg = CONCAT('借阅成功（book_id=', p_book_id, '，剩余库存=', v_stock - 1, '）');
END$$

/* 6. 图书归档（软删除）：不删除 book 行，不删除任何借阅/还书/遗失历史。
      规则：
        - 图书不存在 → 归档失败；
        - 已归档 → 归档失败（幂等提示）；
        - 仍有 borrow_status = 0 的未归还借阅 → 归档失败；
        - 否则置 book.is_archived = 1：图书从在架资产/热度视图与可借校验中消失，历史保留。
      归档后的书不能再被借阅（触发器与 p_borrow_transaction 都会拒绝）；
      人工把 is_archived 改回 0 可恢复在架（管理性更正，需由管理员显式执行）。
      本过程不做事务控制，调用方自管 COMMIT/ROLLBACK。 */
DROP PROCEDURE IF EXISTS `p_archive_book`$$
CREATE DEFINER=CURRENT_USER PROCEDURE `p_archive_book`(IN p_book_id INT, OUT p_msg VARCHAR(200))
SQL SECURITY INVOKER
proc: BEGIN
  DECLARE v_exists INT DEFAULT 0;
  DECLARE v_archived TINYINT DEFAULT NULL;
  DECLARE v_open INT DEFAULT 0;

  SELECT COUNT(*) INTO v_exists FROM `book` WHERE `book_id` = p_book_id;
  IF v_exists = 0 THEN
    SET p_msg = CONCAT('归档失败：图书不存在（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;

  SELECT `is_archived` INTO v_archived FROM `book` WHERE `book_id` = p_book_id FOR UPDATE;
  IF v_archived = 1 THEN
    SET p_msg = CONCAT('归档失败：图书已归档（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;

  SELECT COUNT(*) INTO v_open FROM `book_borrow`
  WHERE `book_id` = p_book_id AND `borrow_status` = 0;
  IF v_open > 0 THEN
    SET p_msg = CONCAT('归档失败：仍有未归还借阅（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;

  UPDATE `book` SET `is_archived` = 1 WHERE `book_id` = p_book_id;
  SET p_msg = CONCAT('归档成功（book_id=', p_book_id, '）');
END$$

DELIMITER ;
