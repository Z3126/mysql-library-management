/* =============================================================================
   图书管理系统 · 自定义函数（4 个）
   只读函数，不修改数据。DROP FUNCTION IF EXISTS 后重建，不影响表中数据。
   ============================================================================= */

USE `books`;

DELIMITER $$

/* 1. 阶梯滞纳金：借期 30 天；逾期 1–10 天 0.5 元/天，
      11–30 天 1 元/天，超过 30 天的部分 2 元/天（分段累加）。 */
DROP FUNCTION IF EXISTS `f_calc_fine`$$
CREATE FUNCTION `f_calc_fine`(p_borrow_date DATE, p_return_date DATE)
RETURNS DECIMAL(10,2)
READS SQL DATA
COMMENT '按逾期天数分段累计计算滞纳金，未归还按CURDATE()估算'
BEGIN
  DECLARE v_overdue INT DEFAULT 0;
  DECLARE v_fine DECIMAL(10,2) DEFAULT 0.00;
  SET v_overdue = DATEDIFF(IFNULL(p_return_date, CURDATE()), p_borrow_date) - 30;
  IF v_overdue <= 0 THEN
    SET v_fine = 0.00;
  ELSEIF v_overdue <= 10 THEN
    SET v_fine = v_overdue * 0.5;
  ELSEIF v_overdue <= 30 THEN
    SET v_fine = 10 * 0.5 + (v_overdue - 10) * 1;
  ELSE
    SET v_fine = 10 * 0.5 + 20 * 1 + (v_overdue - 30) * 2;
  END IF;
  RETURN v_fine;
END$$

/* 2. 押金：定价 × 1.5，图书不存在时返回 0 */
DROP FUNCTION IF EXISTS `f_calc_deposit`$$
CREATE FUNCTION `f_calc_deposit`(p_book_id INT)
RETURNS DECIMAL(10,2)
READS SQL DATA
COMMENT '计算押金=定价*1.5'
BEGIN
  DECLARE v_price DECIMAL(10,2) DEFAULT NULL;
  SELECT `price` INTO v_price FROM `book` WHERE `book_id` = p_book_id;
  IF v_price IS NULL THEN
    RETURN 0.00;
  END IF;
  RETURN ROUND(v_price * 1.5, 2);
END$$

/* 3. 指定用户总借阅次数 */
DROP FUNCTION IF EXISTS `f_get_borrow_count`$$
CREATE FUNCTION `f_get_borrow_count`(p_user_id INT)
RETURNS INT
READS SQL DATA
COMMENT '返回指定用户的总借阅次数'
BEGIN
  DECLARE v_count INT DEFAULT 0;
  SELECT COUNT(*) INTO v_count FROM `book_borrow` WHERE `user_id` = p_user_id;
  RETURN v_count;
END$$

/* 4. 判断某条借阅是否逾期：逾期返回逾期天数，未逾期返回 0 */
DROP FUNCTION IF EXISTS `f_is_overdue`$$
CREATE FUNCTION `f_is_overdue`(p_borrow_id INT)
RETURNS INT
READS SQL DATA
COMMENT '已逾期返回逾期天数，未逾期返回0'
BEGIN
  DECLARE v_days INT DEFAULT 0;
  DECLARE v_status TINYINT DEFAULT NULL;
  SELECT DATEDIFF(CURDATE(), `due_date`), `borrow_status` INTO v_days, v_status
  FROM `book_borrow` WHERE `borrow_id` = p_borrow_id;
  IF v_status = 0 AND v_days > 0 THEN
    RETURN v_days;
  END IF;
  RETURN 0;
END$$

DELIMITER ;
