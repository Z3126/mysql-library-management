/* =============================================================================
   图书管理系统 · 示例数据（课程演示用，非真实个人数据）
   载入顺序（由 tools/db_runner.py init 统一执行）：
     tables.sql → seed.sql → views.sql → functions.sql → procedures.sql → triggers.sql
   原因：示例借阅按“最终状态”直接写入历史数据，必须在库存触发器创建之前完成；
         之后由 db_runner.py 统一创建触发器。不要跳过流程单独在已装好触发器的库上执行。

   重复执行安全：仅当 dept 表为空（全新库）时写入全部示例数据；已有数据时整段跳过，
   因此 db_runner.py init 可以重复执行而不覆盖、不清空已有数据。
   库存口径（在架模型）：total 为现有馆藏册数，已排除历史遗失册数（种子 total 已扣减 3 本遗失）；
   stock = total − borrow_status = 0（未还）的行数。遗失行（status=2）不占在架库存。
   预约数据仅为实验性演示，不代表已实现预约状态机。
   数据演示日期：2026-12-30。涉及 CURDATE() 的逾期查询会随执行日期变化。
   ============================================================================= */

USE `books`;

SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

SET @books_seed_empty = (SELECT COUNT(*) = 0 FROM `dept`);

/* 1. 部门（3 行） */
INSERT INTO `dept` (`dept_id`,`dept_name`,`remark`)
SELECT s.`dept_id`, s.`dept_name`, s.`remark`
FROM (
  SELECT 1 AS `dept_id`, '行政部' AS `dept_name`, '2023-01-01' AS `remark`
  UNION ALL SELECT 2, '后勤部', '2023-01-01'
  UNION ALL SELECT 3, '运维部', '2023-01-01'
) AS s
WHERE @books_seed_empty = 1;

/* 2. 角色（3 行；仅角色标识与名称，不保存无法执行的权限装饰字段） */
INSERT INTO `role` (`role_id`,`role_name`)
SELECT s.`role_id`, s.`role_name`
FROM (
  SELECT 1 AS `role_id`, '普通用户' AS `role_name`
  UNION ALL SELECT 2, '图书管理员'
  UNION ALL SELECT 3, '系统管理员'
) AS s
WHERE @books_seed_empty = 1;

/* 3. 用户（4 行；仅保留业务资料列。口令哈希、证件号、手机号不再入库：
      本项目不做登录，认证与 PII 属于应用/身份系统的职责，避免在练习库中存放可被误用的凭据） */
INSERT INTO `user` (`user_id`,`user_name`,`login_name`,`gender`,`dept_id`,`role_id`,`create_time`)
SELECT s.`user_id`, s.`user_name`, s.`login_name`, s.`gender`, s.`dept_id`, s.`role_id`, s.`create_time`
FROM (
  SELECT 1 AS `user_id`, '小刚' AS `user_name`, 'xiaogang' AS `login_name`,
         '男' AS `gender`, 1 AS `dept_id`, 1 AS `role_id`,
         '2023-01-02 09:00:00' AS `create_time`
  UNION ALL SELECT 2, '小影', 'xiaoying', '女', 1, 1, '2023-01-02 09:05:00'
  UNION ALL SELECT 3, '大梅', 'damei', '女', 2, 2, '2023-01-02 09:10:00'
  UNION ALL SELECT 4, 'admin', 'admin', '男', 3, 3, '2023-01-02 09:15:00'
) AS s
WHERE @books_seed_empty = 1;

/* 4. 图书分类（3 行，parent_id 为 NULL 表示顶级分类） */
INSERT INTO `book_classify` (`classify_id`,`classify_name`,`parent_id`,`remark`)
SELECT s.`classify_id`, s.`classify_name`, s.`parent_id`, s.`remark`
FROM (
  SELECT 1 AS `classify_id`, 'E 军事' AS `classify_name`, CAST(NULL AS SIGNED) AS `parent_id`, '2023-01-02' AS `remark`
  UNION ALL SELECT 2, 'F 经济', NULL, '2023-01-02'
  UNION ALL SELECT 3, 'T 工业技术', NULL, '2023-01-02'
) AS s
WHERE @books_seed_empty = 1;

/* 5. 图书（4 行；total 已扣减种子中的 3 本遗失：书1/书2/书3 各 1 本；stock 已按未归还借阅扣减） */
INSERT INTO `book` (`book_id`,`book_name`,`author`,`price`,`has_cd`,`publisher`,`classify_id`,`total`,`stock`,`isbn`,`create_time`,`remark`)
SELECT s.`book_id`, s.`book_name`, s.`author`, s.`price`, s.`has_cd`, s.`publisher`,
       s.`classify_id`, s.`total`, s.`stock`, s.`isbn`, s.`create_time`, s.`remark`
FROM (
  SELECT 1 AS `book_id`, '微信小程序开发图解案例教程' AS `book_name`, '刘刚' AS `author`, 59.80 AS `price`, 1 AS `has_cd`,
         '人民邮电出版社' AS `publisher`, 3 AS `classify_id`, 999 AS `total`, 998 AS `stock`,
         '9787115450456' AS `isbn`, '2023-01-03 14:20:56' AS `create_time`, CAST(NULL AS CHAR(10)) AS `remark`
  UNION ALL SELECT 2, 'Axure RP8原型设计图解视频教程Web+App', '刘刚', 79.80, 1, '人民邮电出版社', 3, 1999, 1998, '9787115445131', '2023-01-03 14:26:36', NULL
  UNION ALL SELECT 3, '儿童军事小百科', '张柏赫，李京键', 76.80, 1, '吉林出版集团股份有限公司', 1, 499, 498, '9787553478203', '2023-01-03 14:28:52', NULL
  UNION ALL SELECT 4, '牛奶可乐经济学', '[美] 罗伯特·弗兰克 著，闾佳 译', 49.90, 1, '北京联合出版公司', 2, 500, 499, '9787550292505', '2023-01-03 14:34:17', NULL
) AS s
WHERE @books_seed_empty = 1;

/* 6. 借阅记录（17 行，覆盖已还、在借、逾期与遗失） */
INSERT INTO `book_borrow` (`borrow_id`,`user_id`,`book_id`,`borrow_date`,`due_date`,`borrow_status`,`remark`)
SELECT s.`borrow_id`, s.`user_id`, s.`book_id`, s.`borrow_date`, s.`due_date`, s.`borrow_status`, s.`remark`
FROM (
  SELECT 1 AS `borrow_id`, 1 AS `user_id`, 2 AS `book_id`, '2023-04-01' AS `borrow_date`, '2023-05-01' AS `due_date`, 1 AS `borrow_status`, CAST(NULL AS CHAR(10)) AS `remark`
  UNION ALL SELECT 2, 2, 1, '2023-05-14', '2023-06-13', 1, NULL
  UNION ALL SELECT 3, 4, 2, '2023-05-01', '2023-05-31', 2, '图书遗失'
  UNION ALL SELECT 4, 3, 1, '2023-03-01', '2023-03-31', 2, '图书遗失'
  UNION ALL SELECT 5, 2, 1, '2023-07-01', '2023-07-31', 1, NULL
  UNION ALL SELECT 6, 1, 3, '2026-10-20', '2026-11-19', 0, '逾期未还'
  UNION ALL SELECT 7, 3, 4, '2026-10-25', '2026-11-24', 0, '逾期未还'
  UNION ALL SELECT 8, 2, 2, '2026-12-05', '2027-01-04', 0, NULL
  UNION ALL SELECT 9, 4, 1, '2026-12-10', '2027-01-09', 0, NULL
  UNION ALL SELECT 10, 1, 4, '2026-09-10', '2026-10-10', 1, NULL
  UNION ALL SELECT 11, 3, 3, '2026-09-20', '2026-10-20', 1, NULL
  UNION ALL SELECT 12, 2, 3, '2026-10-01', '2026-10-31', 2, '图书遗失'
  UNION ALL SELECT 13, 4, 3, '2026-08-05', '2026-09-04', 1, NULL
  UNION ALL SELECT 14, 1, 2, '2026-07-10', '2026-08-09', 1, NULL
  UNION ALL SELECT 15, 3, 2, '2026-06-15', '2026-07-15', 1, NULL
  UNION ALL SELECT 16, 4, 4, '2026-05-20', '2026-06-19', 1, NULL
  UNION ALL SELECT 17, 2, 4, '2026-04-10', '2026-05-10', 1, NULL
) AS s
WHERE @books_seed_empty = 1;

/* 7. 还书记录（10 行，与已归还的借阅一一对应） */
INSERT INTO `book_return` (`borrow_id`,`return_date`,`operator`,`remark`)
SELECT s.`borrow_id`, s.`return_date`, s.`operator`, s.`remark`
FROM (
  SELECT 1 AS `borrow_id`, '2023-06-03' AS `return_date`, '图书管理员' AS `operator`, '按期归还' AS `remark`
  UNION ALL SELECT 2, '2023-07-14', '图书管理员', '按期归还'
  UNION ALL SELECT 5, '2023-08-01', '图书管理员', '逾期1天归还'
  UNION ALL SELECT 10, '2026-09-30', '图书管理员', '提前归还'
  UNION ALL SELECT 11, '2026-10-18', '图书管理员', '按期归还'
  UNION ALL SELECT 13, '2026-08-28', '图书管理员', '提前归还'
  UNION ALL SELECT 14, '2026-08-05', '图书管理员', '提前归还'
  UNION ALL SELECT 15, '2026-07-10', '图书管理员', '提前归还'
  UNION ALL SELECT 16, '2026-06-15', '图书管理员', '提前归还'
  UNION ALL SELECT 17, '2026-05-05', '图书管理员', '提前归还'
) AS s
WHERE @books_seed_empty = 1;

/* 8. 预约记录（6 行） */
INSERT INTO `book_appoint` (`user_id`,`book_id`,`appoint_time`,`appoint_status`)
SELECT s.`user_id`, s.`book_id`, s.`appoint_time`, s.`appoint_status`
FROM (
  SELECT 1 AS `user_id`, 2 AS `book_id`, '2023-03-30 14:37:40' AS `appoint_time`, 1 AS `appoint_status`
  UNION ALL SELECT 2, 1, '2023-05-10 14:38:31', 1
  UNION ALL SELECT 3, 3, '2026-11-28 14:20:00', 0
  UNION ALL SELECT 4, 2, '2026-12-05 09:05:00', 1
  UNION ALL SELECT 1, 3, '2026-12-10 16:30:00', 0
  UNION ALL SELECT 2, 4, '2026-12-15 11:45:00', 2
) AS s
WHERE @books_seed_empty = 1;

/* 9. 遗失记录（3 行，赔偿金额按定价的 2 倍） */
INSERT INTO `book_lose` (`borrow_id`,`lose_date`,`compensate`,`remark`)
SELECT s.`borrow_id`, s.`lose_date`, s.`compensate`, s.`remark`
FROM (
  SELECT 3 AS `borrow_id`, '2023-05-30' AS `lose_date`, 159.60 AS `compensate`, '按定价2倍赔偿' AS `remark`
  UNION ALL SELECT 4, '2023-05-01', 119.60, '按定价2倍赔偿'
  UNION ALL SELECT 12, '2026-10-31', 153.60, '按定价2倍赔偿'
) AS s
WHERE @books_seed_empty = 1;

SET @books_seed_empty = NULL;
