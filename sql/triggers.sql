/* =============================================================================
   图书管理系统 · 触发器（9 个）
   库存口径：book.stock = book.total − 该图书 borrow_status IN (0, 2) 的借阅行数。
   状态机：0 未还 → 1 已还（写入 book_return，库存 +1）
           0 未还 → 2 遗失（写入 book_lose，库存不变）
   防绕过：
     - 直接 UPDATE book_borrow.borrow_status 流转状态会被 trg_borrow_status_guard 拒绝；
       只有 trg_auto_return / trg_auto_lose 在对应归还/遗失记录已经存在时执行的那一次 0→1 / 0→2 被放行。
     - 直接 DELETE 借阅行会被 trg_borrow_delete_guard 拒绝，借阅历史不可删除。
     - 借阅记录的 user_id / book_id 不允许再改（防止同一行改挂到别的读者或图书造成库存错账）。
   本文件应在 seed.sql 之后载入（示例数据按最终状态直接写入历史记录）。
   ============================================================================= */

USE `books`;

DELIMITER $$

/* 1. 库存为 0 时拒绝新增借阅 */
DROP TRIGGER IF EXISTS `trg_before_borrow_check`$$
CREATE TRIGGER `trg_before_borrow_check` BEFORE INSERT ON `book_borrow`
FOR EACH ROW
BEGIN
  DECLARE v_stock INT DEFAULT 0;
  SELECT `stock` INTO v_stock FROM `book` WHERE `book_id` = NEW.`book_id`;
  IF IFNULL(v_stock,0) < 1 THEN
    SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '库存不足，无法借阅';
  END IF;
END$$

/* 2. 新增借阅后库存自动减 1（唯一的新增扣减点） */
DROP TRIGGER IF EXISTS `trg_auto_borrow`$$
CREATE TRIGGER `trg_auto_borrow` AFTER INSERT ON `book_borrow`
FOR EACH ROW
BEGIN
  UPDATE `book` SET `stock` = `stock` - 1 WHERE `book_id` = NEW.`book_id`;
END$$

/* 3. 防绕过：拒绝直接修改借阅状态、借阅人或图书。
      放行条件仅为：本次更新正是由归还/遗失登记触发的 0→1 或 0→2，且对应的 book_return / book_lose 行已存在。
      借出 0→非0、已还/遗失回退到 0、遗失↔已还等直接流转全部拒绝（SIGNAL SQLSTATE 45000 / errno 1644）。 */
DROP TRIGGER IF EXISTS `trg_borrow_status_guard`$$
CREATE TRIGGER `trg_borrow_status_guard` BEFORE UPDATE ON `book_borrow`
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
CREATE TRIGGER `trg_borrow_delete_guard` BEFORE DELETE ON `book_borrow`
FOR EACH ROW
BEGIN
  SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '借阅记录不允许删除；请通过归还或遗失登记变更状态';
END$$

/* 5. 还书前校验：只有“未归还”的借阅可以归还，日期不得早于借阅日 */
DROP TRIGGER IF EXISTS `trg_before_return_check`$$
CREATE TRIGGER `trg_before_return_check` BEFORE INSERT ON `book_return`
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
CREATE TRIGGER `trg_auto_return` AFTER INSERT ON `book_return`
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
CREATE TRIGGER `trg_before_lose_check` BEFORE INSERT ON `book_lose`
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

/* 8. 遗失登记成功后状态 0→2；借出时库存已减 1，遗失不再加回。
      这次状态更新会被 trg_borrow_status_guard 识别为合法（book_lose 行已存在），不会调整库存。 */
DROP TRIGGER IF EXISTS `trg_auto_lose`$$
CREATE TRIGGER `trg_auto_lose` AFTER INSERT ON `book_lose`
FOR EACH ROW
BEGIN
  UPDATE `book_borrow` SET `borrow_status` = 2 WHERE `borrow_id` = NEW.`borrow_id`;
END$$

/* 9. 图书定价变化时写入审计日志 */
DROP TRIGGER IF EXISTS `trg_update_price_log`$$
CREATE TRIGGER `trg_update_price_log` AFTER UPDATE ON `book`
FOR EACH ROW
BEGIN
  IF NEW.`price` <> OLD.`price` THEN
    INSERT INTO `price_log`(`book_id`,`old_price`,`new_price`,`change_time`)
    VALUES (NEW.`book_id`, OLD.`price`, NEW.`price`, NOW());
  END IF;
END$$

DELIMITER ;
