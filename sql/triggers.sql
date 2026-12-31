/* =============================================================================
   图书管理系统 · 触发器（9 个）
   库存口径（在架模型）：
     book.total = 馆藏总册数（含借出未还；遗失登记时扣减 1，且不得下溢到负数）
     book.stock = 在架可借册数 = book.total − 该图书 borrow_status = 0（未还）的借阅行数
   状态机：0 未还 → 1 已还（写入 book_return，stock +1，total 不变）
           0 未还 → 2 遗失（写入 book_lose，total −1，stock 不变；已借出的那一册从馆藏中核销）
   借期约束：new.due_date 必须等于 new.borrow_date + 30 天，直接 INSERT 也受 BEFORE INSERT 触发器约束。
   唯一活跃：book_borrow 生成列 active_key + uk_borrow_active 保证同一用户同一书至多一条 0/2 活跃行；
             已还（status=1）不占位，归还后可以再次借阅并保留历史。
   防绕过：
     - 直接 UPDATE book_borrow.borrow_status 流转状态会被 trg_borrow_status_guard 拒绝；
       只有 trg_auto_return / trg_auto_lose 在对应归还/遗失记录已经存在时执行的那一次 0→1 / 0→2 被放行。
     - 直接 DELETE 借阅行会被 trg_borrow_delete_guard 拒绝，借阅历史不可删除。
     - 借阅记录的 user_id / book_id 不允许再改（防止同一行改挂到别的读者或图书造成库存错账）。
     - 已归档（is_archived=1）的图书不能新增借阅。
   本文件应在 seed.sql 之后载入（示例数据按最终状态直接写入历史记录）。
   ============================================================================= */

SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

USE `books`;

DELIMITER $$

/* 1. 新增借阅前校验：已归档拒绝、库存为 0 拒绝、借期必须恰好 30 天 */
DROP TRIGGER IF EXISTS `trg_before_borrow_check`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_before_borrow_check` BEFORE INSERT ON `book_borrow`
FOR EACH ROW
BEGIN
  DECLARE v_stock INT DEFAULT 0;
  DECLARE v_archived TINYINT DEFAULT 0;
  SELECT `stock`, `is_archived` INTO v_stock, v_archived
  FROM `book` WHERE `book_id` = NEW.`book_id`;
  IF IFNULL(v_archived, 0) = 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '图书已归档，无法借阅';
  END IF;
  IF IFNULL(v_stock,0) < 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '库存不足，无法借阅';
  END IF;
  IF NEW.`due_date` <> DATE_ADD(NEW.`borrow_date`, INTERVAL 30 DAY) THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '借期必须为30天（due_date = borrow_date + 30天）';
  END IF;
END$$

/* 2. 新增借阅后库存自动减 1（唯一的新增扣减点） */
DROP TRIGGER IF EXISTS `trg_auto_borrow`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_auto_borrow` AFTER INSERT ON `book_borrow`
FOR EACH ROW
BEGIN
  UPDATE `book` SET `stock` = `stock` - 1 WHERE `book_id` = NEW.`book_id`;
END$$

/* 3. 防绕过：拒绝直接修改借阅状态、借阅人或图书。
      放行条件仅为：本次更新正是由归还/遗失登记触发的 0→1 或 0→2，且对应的 book_return / book_lose 行已存在。
      借出 0→非0、已还/遗失回退到 0、遗失↔已还等直接流转全部拒绝（SIGNAL SQLSTATE 45000 / errno 1644）。 */
DROP TRIGGER IF EXISTS `trg_borrow_status_guard`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_borrow_status_guard` BEFORE UPDATE ON `book_borrow`
FOR EACH ROW
BEGIN
  IF NEW.`borrow_status` <> OLD.`borrow_status` THEN
    IF OLD.`borrow_status` = 0 AND NEW.`borrow_status` = 1
       AND EXISTS (SELECT 1 FROM `book_return` WHERE `borrow_id` = OLD.`borrow_id`) THEN
      DO 0;
    ELSEIF OLD.`borrow_status` = 0 AND NEW.`borrow_status` = 2
       AND EXISTS (SELECT 1 FROM `book_lose` WHERE `borrow_id` = OLD.`borrow_id`) THEN
      DO 0;
    ELSE
      SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '借阅状态只能通过归还或遗失登记变更，禁止直接修改';
    END IF;
  END IF;
  IF NEW.`book_id` <> OLD.`book_id` OR NEW.`user_id` <> OLD.`user_id` THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '借阅记录的图书与借阅人不允许修改';
  END IF;
END$$

/* 4. 防绕过：借阅记录不允许删除（无论未还、已还还是遗失），保留完整借阅历史。 */
DROP TRIGGER IF EXISTS `trg_borrow_delete_guard`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_borrow_delete_guard` BEFORE DELETE ON `book_borrow`
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '借阅记录不允许删除；请通过归还或遗失登记变更状态';
END$$

/* 5. 还书前校验：只有“未归还”的借阅可以归还，日期不得早于借阅日 */
DROP TRIGGER IF EXISTS `trg_before_return_check`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_before_return_check` BEFORE INSERT ON `book_return`
FOR EACH ROW
BEGIN
  DECLARE v_status TINYINT DEFAULT NULL;
  DECLARE v_borrow_date DATE DEFAULT NULL;
  SELECT `borrow_status`, `borrow_date` INTO v_status, v_borrow_date
  FROM `book_borrow` WHERE `borrow_id` = NEW.`borrow_id`;
  IF v_status IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '还书失败：借阅记录不存在';
  END IF;
  IF v_status <> 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '还书失败：该借阅已归还或已登记遗失';
  END IF;
  IF NEW.`return_date` < v_borrow_date THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '还书失败：归还日期早于借阅日期';
  END IF;
END$$

/* 6. 还书登记成功后库存加 1，借阅状态 0→1。
      这次状态更新会被 trg_borrow_status_guard 识别为合法（book_return 行已存在），不会二次调整库存。 */
DROP TRIGGER IF EXISTS `trg_auto_return`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_auto_return` AFTER INSERT ON `book_return`
FOR EACH ROW
BEGIN
  DECLARE v_book INT DEFAULT NULL;
  SELECT `book_id` INTO v_book FROM `book_borrow` WHERE `borrow_id` = NEW.`borrow_id`;
  IF v_book IS NOT NULL THEN
    UPDATE `book` SET `stock` = `stock` + 1 WHERE `book_id` = v_book;
    UPDATE `book_borrow` SET `borrow_status` = 1 WHERE `borrow_id` = NEW.`borrow_id`;
  END IF;
END$$

/* 7. 遗失登记前校验：只有“未归还”的借阅可以登记遗失 */
DROP TRIGGER IF EXISTS `trg_before_lose_check`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_before_lose_check` BEFORE INSERT ON `book_lose`
FOR EACH ROW
BEGIN
  DECLARE v_status TINYINT DEFAULT NULL;
  DECLARE v_borrow_date DATE DEFAULT NULL;
  SELECT `borrow_status`, `borrow_date` INTO v_status, v_borrow_date
  FROM `book_borrow` WHERE `borrow_id` = NEW.`borrow_id`;
  IF v_status IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '遗失登记失败：借阅记录不存在';
  END IF;
  IF v_status <> 0 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '遗失登记失败：该借阅已归还或已登记遗失';
  END IF;
  IF NEW.`lose_date` < v_borrow_date THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '遗失登记失败：遗失日期早于借阅日期';
  END IF;
END$$

/* 8. 遗失登记成功后：馆藏 total 扣 1（不得下溢），借阅状态 0→2。
      借出时 stock 已减 1，遗失核销的是馆藏总册数（total），在架 stock 不变：
        total' = total − 1，stock' = stock，未还行数' = 未还行数 − 1，
        仍然满足 stock' = total' − 未还行数'。
      若图书不存在或 total < 1，则中止整条遗失登记（SIGNAL 使 INSERT 回滚）。 */
DROP TRIGGER IF EXISTS `trg_auto_lose`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_auto_lose` AFTER INSERT ON `book_lose`
FOR EACH ROW
BEGIN
  DECLARE v_book INT DEFAULT NULL;
  DECLARE v_total INT DEFAULT NULL;
  SELECT `book_id` INTO v_book FROM `book_borrow` WHERE `borrow_id` = NEW.`borrow_id`;
  SELECT `total` INTO v_total FROM `book` WHERE `book_id` = v_book FOR UPDATE;
  IF v_total IS NULL THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '遗失登记失败：图书不存在，无法扣减馆藏数量';
  END IF;
  IF v_total < 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '遗失登记失败：馆藏数量不足，无法扣减（total 不得为负）';
  END IF;
  UPDATE `book` SET `total` = `total` - 1 WHERE `book_id` = v_book AND `total` >= 1;
  UPDATE `book_borrow` SET `borrow_status` = 2 WHERE `borrow_id` = NEW.`borrow_id`;
END$$

/* 9. 图书定价变化时写入审计日志 */
DROP TRIGGER IF EXISTS `trg_update_price_log`$$
CREATE DEFINER=CURRENT_USER TRIGGER `trg_update_price_log` AFTER UPDATE ON `book`
FOR EACH ROW
BEGIN
  IF NEW.`price` <> OLD.`price` THEN
    INSERT INTO `price_log`(`book_id`,`old_price`,`new_price`,`change_time`)
    VALUES (NEW.`book_id`, OLD.`price`, NEW.`price`, NOW());
  END IF;
END$$

DELIMITER ;
