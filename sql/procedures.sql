/* =============================================================================
   图书管理系统 · 存储过程（5 个）
   1–4 为只读游标报表；5 为借书步骤，不包含任何事务控制语句。
   DROP PROCEDURE IF EXISTS 后重建，不影响表中数据。
   ============================================================================= */

USE `books`;

DELIMITER $$

/* 1. 分类资产报表：游标逐行读取分类，统计种类数与库存金额 */
DROP PROCEDURE IF EXISTS `p_generate_report`$$
CREATE PROCEDURE `p_generate_report`()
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
       OR classify_id IN (SELECT classify_id FROM `book_classify` WHERE parent_id = v_id);
    SELECT CONCAT('分类：', v_name, ' | 种类数：', v_kinds, ' | 总资产：￥', FORMAT(v_assets, 2)) AS report_line;
  END LOOP;
  CLOSE cur;
  SELECT '============== 报表结束 ==============' AS report_title;
END$$

/* 2. 未还图书的滞纳金清单：按当前日期估算 */
DROP PROCEDURE IF EXISTS `p_overdue_users`$$
CREATE PROCEDURE `p_overdue_users`()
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

/* 3. 借阅次数 Top 3 */
DROP PROCEDURE IF EXISTS `p_top_reader_report`$$
CREATE PROCEDURE `p_top_reader_report`()
BEGIN
  DECLARE v_done INT DEFAULT 0;
  DECLARE v_rank INT DEFAULT 1;
  DECLARE v_name VARCHAR(30); DECLARE v_cnt INT;
  DECLARE cur CURSOR FOR
    SELECT user_name, borrow_count FROM `v_user_borrow_stats`
    ORDER BY borrow_count DESC, user_id ASC LIMIT 3;
  DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

  SELECT '===== 读者借阅排行榜 Top3 =====' AS report_title;
  OPEN cur;
  read_loop: LOOP
    FETCH cur INTO v_name, v_cnt;
    IF v_done = 1 THEN
      LEAVE read_loop;
    END IF;
    SELECT CONCAT('第', v_rank, '名 | 姓名：', v_name, ' | 借阅次数：', v_cnt) AS report_line;
    SET v_rank = v_rank + 1;
  END LOOP;
  CLOSE cur;
END$$

/* 4. 遗失赔偿清单 */
DROP PROCEDURE IF EXISTS `p_book_lose_report`$$
CREATE PROCEDURE `p_book_lose_report`()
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
      过程只做三件事：对目标图书加行锁并读取库存、校验、写入借阅记录（由触发器扣减库存）。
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
CREATE PROCEDURE `p_borrow_transaction`(IN p_user_id INT, IN p_book_id INT, OUT p_msg VARCHAR(200))
proc: BEGIN
  DECLARE v_stock INT DEFAULT NULL;
  DECLARE v_error VARCHAR(512) DEFAULT '';
  DECLARE v_failed BOOLEAN DEFAULT FALSE;
  DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_error = MESSAGE_TEXT;
    SET v_failed = TRUE;
  END;

  SELECT `stock` INTO v_stock FROM `book` WHERE `book_id` = p_book_id FOR UPDATE;
  IF v_stock IS NULL THEN
    SET p_msg = CONCAT('借阅失败：图书不存在（book_id=', p_book_id, '）');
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

DELIMITER ;
