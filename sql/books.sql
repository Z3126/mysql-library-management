/* =============================================================================
   图书管理系统 · 数据库初始化脚本
   目标环境：MySQL 8.0（InnoDB / utf8mb4），数据库名：books
   内容：建库建表、示例数据、视图、函数、存储过程、触发器
   执行：mysql -u root -p --default-character-set=utf8mb4 < sql/books.sql
   注意：脚本会先删除并重建 books 数据库，请勿对已有数据的库直接执行。
   ============================================================================= */

DROP DATABASE IF EXISTS books;
CREATE DATABASE books DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE books;

/* ============================ 一、建表 ============================ */

/* 1. 部门表 dept */
DROP TABLE IF EXISTS `dept`;
CREATE TABLE `dept` (
  `dept_id`   INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '部门编号',
  `dept_name` VARCHAR(50)  NOT NULL                COMMENT '部门名称',
  `remark`    VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`dept_id`),
  UNIQUE KEY `uk_dept_name` (`dept_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='部门表';

/* 2. 角色表 role */
DROP TABLE IF EXISTS `role`;
CREATE TABLE `role` (
  `role_id`    INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '角色编号',
  `role_name`  VARCHAR(30)  NOT NULL                COMMENT '角色名称',
  `permission` VARCHAR(200) DEFAULT NULL            COMMENT '权限描述',
  PRIMARY KEY (`role_id`),
  UNIQUE KEY `uk_role_name` (`role_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='角色表';

/* 3. 用户表 user */
DROP TABLE IF EXISTS `user`;
CREATE TABLE `user` (
  `user_id`     INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '用户编号',
  `user_name`   VARCHAR(30)  NOT NULL                COMMENT '姓名',
  `login_name`  VARCHAR(30)  NOT NULL                COMMENT '登录名',
  `password`    VARCHAR(64)  NOT NULL                COMMENT 'BCrypt 密码哈希（示例值）',
  `id_card`     VARCHAR(18)  DEFAULT NULL            COMMENT '身份证号(敏感)',
  `phone`       VARCHAR(11)  DEFAULT NULL            COMMENT '手机号(敏感)',
  `gender`      CHAR(1)      DEFAULT NULL            COMMENT '性别(男/女)',
  `dept_id`     INT UNSIGNED DEFAULT NULL            COMMENT '所属部门',
  `role_id`     INT UNSIGNED NOT NULL                COMMENT '所属角色',
  `create_time` DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`user_id`),
  UNIQUE KEY `uk_login_name` (`login_name`),
  KEY `idx_user_dept` (`dept_id`),
  CONSTRAINT `fk_user_dept` FOREIGN KEY (`dept_id`) REFERENCES `dept` (`dept_id`),
  CONSTRAINT `fk_user_role` FOREIGN KEY (`role_id`) REFERENCES `role` (`role_id`),
  CONSTRAINT `chk_user_gender` CHECK (`gender` IN ('男', '女') OR `gender` IS NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='用户表';

/* 4. 图书分类表 book_classify（父子层级，顶级父编号为0） */
DROP TABLE IF EXISTS `book_classify`;
CREATE TABLE `book_classify` (
  `classify_id`   INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '分类编号',
  `classify_name` VARCHAR(50)  NOT NULL                COMMENT '分类名称',
  `parent_id`     INT UNSIGNED NOT NULL DEFAULT 0      COMMENT '父分类编号(0为顶级)',
  `remark`        VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`classify_id`),
  UNIQUE KEY `uk_classify_name` (`classify_name`),
  KEY `idx_classify_parent` (`parent_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书分类表';

/* 5. 图书表 book */
DROP TABLE IF EXISTS `book`;
CREATE TABLE `book` (
  `book_id`     INT UNSIGNED  NOT NULL AUTO_INCREMENT COMMENT '图书编号',
  `book_name`   VARCHAR(100)  NOT NULL                COMMENT '书名',
  `author`      VARCHAR(50)   NOT NULL                COMMENT '作者',
  `price`       DECIMAL(10,2) NOT NULL                COMMENT '定价',
  `has_cd`      TINYINT       NOT NULL DEFAULT 0      COMMENT '是否有光盘 0无 1有',
  `publisher`   VARCHAR(50)   DEFAULT NULL            COMMENT '出版社',
  `classify_id` INT UNSIGNED  NOT NULL                COMMENT '所属分类',
  `total`       INT           NOT NULL DEFAULT 0      COMMENT '馆藏总数量',
  `stock`       INT           NOT NULL DEFAULT 0      COMMENT '可借库存',
  `isbn`        VARCHAR(20)   DEFAULT NULL            COMMENT 'ISBN',
  `create_time` DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `remark`      VARCHAR(100)  DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`book_id`),
  UNIQUE KEY `uk_book_isbn` (`isbn`),
  KEY `idx_book_classify` (`classify_id`),
  CONSTRAINT `fk_book_classify` FOREIGN KEY (`classify_id`) REFERENCES `book_classify` (`classify_id`),
  CONSTRAINT `chk_book_price` CHECK (`price` >= 0),
  CONSTRAINT `chk_book_stock` CHECK (`stock` >= 0 AND `stock` <= `total`),
  CONSTRAINT `chk_book_cd` CHECK (`has_cd` IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书表';

/* 6. 借阅表 book_borrow */
DROP TABLE IF EXISTS `book_borrow`;
CREATE TABLE `book_borrow` (
  `borrow_id`     INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '借阅编号',
  `user_id`       INT UNSIGNED NOT NULL                COMMENT '借阅人',
  `book_id`       INT UNSIGNED NOT NULL                COMMENT '图书编号',
  `borrow_date`   DATE         NOT NULL                COMMENT '借阅日期',
  `due_date`      DATE         NOT NULL                COMMENT '应归还日期(借期30天)',
  `borrow_status` TINYINT      NOT NULL DEFAULT 0      COMMENT '状态 0未还 1已还 2遗失',
  `remark`        VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`borrow_id`),
  KEY `idx_borrow_user` (`user_id`),
  KEY `idx_borrow_book` (`book_id`),
  CONSTRAINT `fk_borrow_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`user_id`),
  CONSTRAINT `fk_borrow_book` FOREIGN KEY (`book_id`) REFERENCES `book` (`book_id`),
  CONSTRAINT `chk_borrow_status` CHECK (`borrow_status` IN (0, 1, 2)),
  CONSTRAINT `chk_borrow_dates` CHECK (`due_date` >= `borrow_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='借阅登记表';

/* 7. 还书表 book_return */
DROP TABLE IF EXISTS `book_return`;
CREATE TABLE `book_return` (
  `return_id`   INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '还书编号',
  `borrow_id`   INT UNSIGNED NOT NULL                COMMENT '对应借阅编号',
  `return_date` DATE         NOT NULL                COMMENT '实际归还日期',
  `operator`    VARCHAR(30)  DEFAULT NULL            COMMENT '经办人',
  `remark`      VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`return_id`),
  UNIQUE KEY `uk_return_borrow` (`borrow_id`),
  CONSTRAINT `fk_return_borrow` FOREIGN KEY (`borrow_id`) REFERENCES `book_borrow` (`borrow_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='还书登记表';

/* 8. 预约表 book_appoint */
DROP TABLE IF EXISTS `book_appoint`;
CREATE TABLE `book_appoint` (
  `appoint_id`     INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '预约编号',
  `user_id`        INT UNSIGNED NOT NULL                COMMENT '预约人',
  `book_id`        INT UNSIGNED NOT NULL                COMMENT '预约图书',
  `appoint_time`   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '预约时间',
  `appoint_status` TINYINT      NOT NULL DEFAULT 0      COMMENT '状态 0预约中 1已完成 2已取消',
  PRIMARY KEY (`appoint_id`),
  KEY `idx_appoint_user` (`user_id`),
  KEY `idx_appoint_book` (`book_id`),
  CONSTRAINT `fk_appoint_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`user_id`),
  CONSTRAINT `fk_appoint_book` FOREIGN KEY (`book_id`) REFERENCES `book` (`book_id`),
  CONSTRAINT `chk_appoint_status` CHECK (`appoint_status` IN (0, 1, 2))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='借阅预约表';

/* 9. 遗失表 book_lose */
DROP TABLE IF EXISTS `book_lose`;
CREATE TABLE `book_lose` (
  `lose_id`          INT UNSIGNED  NOT NULL AUTO_INCREMENT COMMENT '遗失编号',
  `borrow_id`        INT UNSIGNED  NOT NULL                COMMENT '对应借阅编号',
  `lose_date`        DATE          NOT NULL                COMMENT '遗失登记日期',
  `compensate`       DECIMAL(10,2) NOT NULL DEFAULT 0.00    COMMENT '赔偿金额',
  `remark`           VARCHAR(100)  DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`lose_id`),
  UNIQUE KEY `uk_lose_borrow` (`borrow_id`),
  CONSTRAINT `fk_lose_borrow` FOREIGN KEY (`borrow_id`) REFERENCES `book_borrow` (`borrow_id`),
  CONSTRAINT `chk_lose_compensate` CHECK (`compensate` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书遗失登记表';

/* 10. 图书价格变更审计表 price_log */
DROP TABLE IF EXISTS `price_log`;
CREATE TABLE `price_log` (
  `log_id`      INT UNSIGNED  NOT NULL AUTO_INCREMENT COMMENT '日志编号',
  `book_id`     INT UNSIGNED  NOT NULL                COMMENT '图书编号',
  `old_price`   DECIMAL(10,2) NOT NULL                COMMENT '原价',
  `new_price`   DECIMAL(10,2) NOT NULL                COMMENT '新价',
  `change_time` DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '修改时间',
  PRIMARY KEY (`log_id`),
  KEY `idx_log_book` (`book_id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书价格变更审计日志';

/* ============================ 二、示例数据（主表 → 从表） ============================ */
/* 所有姓名、部门与借阅记录均为课程项目示例；图书书目信息为公开出版信息。
   库存口径：stock = total − 未归还(borrow_status=0) − 已遗失(borrow_status=2)。
   数据演示日期：2026-12-30。涉及 CURDATE() 的逾期查询会随执行日期变化。 */

/* 2.1 部门 */
INSERT INTO `dept` (`dept_id`,`dept_name`,`remark`) VALUES
(1,'行政部','2023-01-01'),
(2,'后勤部','2023-01-01'),
(3,'运维部','2023-01-01');

/* 2.2 角色 */
INSERT INTO `role` (`role_id`,`role_name`,`permission`) VALUES
(1,'普通用户','BORROW,APPOINT'),
(2,'图书管理员','BOOK_CRUD,BORROW_AUDIT'),
(3,'系统管理员','ALL');

/* 2.3 用户（演示账号；密码列保存 BCrypt 哈希，不保存明文） */
INSERT INTO `user` (`user_id`,`user_name`,`login_name`,`password`,`id_card`,`phone`,`gender`,`dept_id`,`role_id`,`create_time`) VALUES
(1,'小刚','xiaogang','$2b$12$pqqYTfGd0HNPp.LMOAj5/Oiq9Uz0A1s9ghKsjUKsXvEQWmXOygvzK',NULL,NULL,'男',1,1,'2023-01-02 09:00:00'),
(2,'小影','xiaoying','$2b$12$pqqYTfGd0HNPp.LMOAj5/Oiq9Uz0A1s9ghKsjUKsXvEQWmXOygvzK',NULL,NULL,'女',1,1,'2023-01-02 09:05:00'),
(3,'大梅','damei','$2b$12$pqqYTfGd0HNPp.LMOAj5/Oiq9Uz0A1s9ghKsjUKsXvEQWmXOygvzK',NULL,NULL,'女',2,2,'2023-01-02 09:10:00'),
(4,'admin','admin','$2b$12$pqqYTfGd0HNPp.LMOAj5/Oiq9Uz0A1s9ghKsjUKsXvEQWmXOygvzK',NULL,NULL,'男',3,3,'2023-01-02 09:15:00');

/* 2.4 图书分类（当前示例均为顶级分类） */
INSERT INTO `book_classify` (`classify_id`,`classify_name`,`parent_id`,`remark`) VALUES
(1,'E 军事',0,'2023-01-02'),
(2,'F 经济',0,'2023-01-02'),
(3,'T 工业技术',0,'2023-01-02');

/* 2.5 图书（可借库存 = 馆藏总量 − 在借或遗失未归） */
INSERT INTO `book` (`book_id`,`book_name`,`author`,`price`,`has_cd`,`publisher`,`classify_id`,`total`,`stock`,`isbn`,`create_time`,`remark`) VALUES
(1,'微信小程序开发图解案例教程','刘刚',59.80,1,'人民邮电出版社',3,1000,998,'9787115450456','2023-01-03 14:20:56',NULL),
(2,'Axure RP8原型设计图解视频教程Web+App','刘刚',79.80,1,'人民邮电出版社',3,2000,1998,'9787115445131','2023-01-03 14:26:36',NULL),
(3,'儿童军事小百科','张柏赫，李京键',76.80,1,'吉林出版集团股份有限公司',1,500,498,'9787553478203','2023-01-03 14:28:52',NULL),
(4,'牛奶可乐经济学','[美] 罗伯特·弗兰克 著，闾佳 译',49.90,1,'北京联合出版公司',2,500,499,'9787550292505','2023-01-03 14:34:17',NULL);

/* 2.6 借阅记录（覆盖已还、在借、逾期与遗失） */
INSERT INTO `book_borrow` (`borrow_id`,`user_id`,`book_id`,`borrow_date`,`due_date`,`borrow_status`,`remark`) VALUES
(1,1,2,'2023-04-01','2023-06-03',1,NULL),
(2,2,1,'2023-05-14','2023-07-14',1,NULL),
(3,4,2,'2023-05-01','2023-05-30',2,'图书遗失'),
(4,3,1,'2023-03-01','2023-05-01',2,'图书遗失'),
(5,2,1,'2023-07-01','2023-07-31',1,NULL),
(6,1,3,'2026-10-20','2026-11-19',0,'逾期未还'),
(7,3,4,'2026-10-25','2026-11-24',0,'逾期未还'),
(8,2,2,'2026-12-05','2027-01-04',0,NULL),
(9,4,1,'2026-12-10','2027-01-09',0,NULL),
(10,1,4,'2026-09-10','2026-10-10',1,NULL),
(11,3,3,'2026-09-20','2026-10-20',1,NULL),
(12,2,3,'2026-10-01','2026-10-31',2,'图书遗失'),
(13,4,3,'2026-08-05','2026-09-04',1,NULL),
(14,1,2,'2026-07-10','2026-08-09',1,NULL),
(15,3,2,'2026-06-15','2026-07-15',1,NULL),
(16,4,4,'2026-05-20','2026-06-19',1,NULL),
(17,2,4,'2026-04-10','2026-05-10',1,NULL);

/* 2.7 还书记录（与已归还的借阅一一对应） */
INSERT INTO `book_return` (`borrow_id`,`return_date`,`operator`,`remark`) VALUES
(1,'2023-06-03','图书管理员','按期归还'),
(2,'2023-07-14','图书管理员','按期归还'),
(5,'2023-08-01','图书管理员','逾期1天归还'),
(10,'2026-09-30','图书管理员','提前归还'),
(11,'2026-10-18','图书管理员','按期归还'),
(13,'2026-08-28','图书管理员','提前归还'),
(14,'2026-08-05','图书管理员','提前归还'),
(15,'2026-07-10','图书管理员','提前归还'),
(16,'2026-06-15','图书管理员','提前归还'),
(17,'2026-05-05','图书管理员','提前归还');

/* 2.8 预约记录 */
INSERT INTO `book_appoint` (`user_id`,`book_id`,`appoint_time`,`appoint_status`) VALUES
(1,2,'2023-03-30 14:37:40',1),
(2,1,'2023-05-10 14:38:31',1),
(3,3,'2026-11-28 14:20:00',0),
(4,2,'2026-12-05 09:05:00',1),
(1,3,'2026-12-10 16:30:00',0),
(2,4,'2026-12-15 11:45:00',2);

/* 2.9 遗失记录（赔偿金额按定价的 2 倍） */
INSERT INTO `book_lose` (`borrow_id`,`lose_date`,`compensate`,`remark`) VALUES
(3,'2023-05-30',159.60,'按定价2倍赔偿'),
(4,'2023-05-01',119.60,'按定价2倍赔偿'),
(12,'2026-10-31',153.60,'按定价2倍赔偿');

/* ============================ 三、视图（9项） ============================ */

/* 3.1 借阅明细（仅输出业务字段，不暴露密码、身份证号、手机号） */
CREATE OR REPLACE VIEW `v_borrow_info` AS
SELECT b.borrow_id,
       u.user_name,
       k.book_name,
       b.borrow_date,
       b.due_date,
       CASE b.borrow_status WHEN 0 THEN '借出未还' WHEN 1 THEN '已归还' ELSE '已遗失' END AS status_text
FROM `book_borrow` b
JOIN `user` u ON b.user_id = u.user_id
JOIN `book` k ON b.book_id = k.book_id;

/* 3.2 用户安全视图：部门为空时显示"未分配" */
CREATE OR REPLACE VIEW `v_user_safe_info` AS
SELECT u.user_id,
       u.user_name,
       u.login_name,
       IFNULL(d.dept_name,'未分配') AS dept_name,
       r.role_name,
       u.create_time
FROM `user` u
LEFT JOIN `dept` d ON u.dept_id = d.dept_id
JOIN `role` r ON u.role_id = r.role_id;

/* 3.3 读者借阅统计：保留未借阅的读者，计数为 0 */
CREATE OR REPLACE VIEW `v_user_borrow_stats` AS
SELECT u.user_id,
       u.user_name,
       COUNT(b.borrow_id) AS borrow_count
FROM `user` u
LEFT JOIN `book_borrow` b ON u.user_id = b.user_id
GROUP BY u.user_id, u.user_name;

/* 3.4 图书借阅次数：保留从未借出的书，计数为 0 */
CREATE OR REPLACE VIEW `v_book_hot` AS
SELECT k.book_id,
       k.book_name,
       c.classify_name,
       COUNT(b.borrow_id) AS borrow_times
FROM `book` k
LEFT JOIN `book_classify` c ON k.classify_id = c.classify_id
LEFT JOIN `book_borrow` b ON k.book_id = b.book_id
GROUP BY k.book_id, k.book_name, c.classify_name;

/* 3.5 借阅次数 Top 3（次数相同时按 user_id 升序） */
CREATE OR REPLACE VIEW `v_top_reader` AS
SELECT user_id, user_name, borrow_count
FROM `v_user_borrow_stats`
ORDER BY borrow_count DESC, user_id ASC
LIMIT 3;

/* 3.6 分类库存资产：定价 × 库存，包含直属子分类，按金额降序 */
CREATE OR REPLACE VIEW `v_classify_assets` AS
SELECT c.classify_id,
       c.classify_name,
       COUNT(k.book_id)                      AS book_kinds,
       IFNULL(SUM(k.total),0)                AS total_qty,
       IFNULL(SUM(k.price * k.stock),0.00)   AS assets_amount
FROM `book_classify` c
LEFT JOIN `book` k
       ON k.classify_id = c.classify_id
       OR k.classify_id IN (SELECT s.classify_id FROM `book_classify` s WHERE s.parent_id = c.classify_id)
GROUP BY c.classify_id, c.classify_name
ORDER BY assets_amount DESC;

/* 3.7 逾期记录视图：未归还且逾期超过30天 */
CREATE OR REPLACE VIEW `v_overdue_records` AS
SELECT b.borrow_id,
       u.user_name,
       k.book_name,
       b.borrow_date,
       b.due_date,
       DATEDIFF(CURDATE(), b.due_date) AS overdue_days
FROM `book_borrow` b
JOIN `user` u ON b.user_id = u.user_id
JOIN `book` k ON b.book_id = k.book_id
WHERE b.borrow_status = 0
  AND DATEDIFF(CURDATE(), b.due_date) > 30;

/* 3.8 保留一个可修改的轻量视图，便于演示 ALTER VIEW / DROP VIEW */
CREATE OR REPLACE VIEW `v_demo_temp` AS
SELECT book_id, book_name FROM `book`;

/* 3.9 三个常用查询视图：用户资料、全部借阅、已归还明细 */

/* 用户信息查询视图：一行查出用户 + 部门 + 角色（部门为空显示 NULL，交由前台兜底） */
CREATE OR REPLACE VIEW `user_info_view` AS
SELECT u.user_id      AS user_id,
       u.user_name    AS user_name,
       u.login_name   AS login_name,
       d.dept_name    AS dept_name,
       r.role_name    AS role_name
FROM `user` u
LEFT JOIN `dept` d ON u.dept_id = d.dept_id
JOIN `role` r ON u.role_id = r.role_id;

/* 用户借阅图书查询视图：用户 + 图书 + 借阅（左连还书取得实际归还日期） */
CREATE OR REPLACE VIEW `user_book_borrow_view` AS
SELECT u.user_id     AS user_id,
       u.login_name  AS login_name,
       u.user_name   AS user_name,
       b.book_name   AS book_name,
       b.publisher   AS publisher,
       bb.borrow_date AS borrow_date,
       br.return_date AS return_date
FROM `book_borrow` bb
JOIN `user` u ON bb.user_id = u.user_id
JOIN `book` b ON bb.book_id = b.book_id
LEFT JOIN `book_return` br ON br.borrow_id = bb.borrow_id;

/* 用户还书查询视图：只保留已产生还书记录的借阅（内连还书表） */
CREATE OR REPLACE VIEW `user_book_return_view` AS
SELECT u.user_id     AS user_id,
       u.login_name  AS login_name,
       u.user_name   AS user_name,
       b.book_name   AS book_name,
       bb.borrow_date AS borrow_date,
       br.return_date AS return_date
FROM `book_return` br
JOIN `book_borrow` bb ON br.borrow_id = bb.borrow_id
JOIN `user` u ON bb.user_id = u.user_id
JOIN `book` b ON bb.book_id = b.book_id;

/* ============================ 四、自定义函数（4项） ============================ */

/* 4.1 阶梯滞纳金：借期 30 天；逾期 1–10 天 0.5 元/天，
       11–30 天 1 元/天，超过 30 天的部分 2 元/天（分段累加）。 */
DELIMITER $$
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

/* 4.2 押金：定价 × 1.5，图书不存在时返回 0 */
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

/* 4.3 指定用户总借阅次数 */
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

/* 4.4 判断某条借阅是否逾期：逾期返回逾期天数，未逾期返回0 */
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

/* ============================ 五、存储过程与游标（5项） ============================ */

/* 5.1 分类资产报表：游标逐行读取分类，统计种类数与库存金额 */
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

/* 5.2 未还图书的滞纳金清单：按当前日期估算 */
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

/* 5.3 借阅次数 Top 3 */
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

/* 5.4 遗失赔偿清单 */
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

/* 5.5 借书事务：对目标图书加行锁，库存校验与借阅登记在同一事务中完成；
       任何 SQL 异常均回滚，并将数据库错误信息返回给调用方。 */
DROP PROCEDURE IF EXISTS `p_borrow_transaction`$$
CREATE PROCEDURE `p_borrow_transaction`(IN p_user_id INT, IN p_book_id INT, OUT p_msg VARCHAR(200))
proc: BEGIN
  DECLARE v_stock INT DEFAULT NULL;
  DECLARE v_error VARCHAR(512) DEFAULT '';
  DECLARE v_failed BOOLEAN DEFAULT FALSE;
  DECLARE CONTINUE HANDLER FOR SQLEXCEPTION
  BEGIN
    GET DIAGNOSTICS CONDITION 1 v_error = MESSAGE_TEXT;
    ROLLBACK;
    SET v_failed = TRUE;
  END;

  START TRANSACTION;
  SELECT `stock` INTO v_stock FROM `book` WHERE `book_id` = p_book_id FOR UPDATE;
  IF v_stock IS NULL THEN
    ROLLBACK;
    SET p_msg = CONCAT('借阅失败：图书不存在（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;
  IF v_stock < 1 THEN
    ROLLBACK;
    SET p_msg = CONCAT('借阅失败：库存不足（book_id=', p_book_id, '）');
    LEAVE proc;
  END IF;
  INSERT INTO `book_borrow`(`user_id`,`book_id`,`borrow_date`,`due_date`,`borrow_status`,`remark`)
  VALUES (p_user_id, p_book_id, CURDATE(), DATE_ADD(CURDATE(), INTERVAL 30 DAY), 0, '过程借出');
  IF v_failed THEN
    SET p_msg = LEFT(CONCAT('借阅失败：', v_error, '（book_id=', p_book_id, '）'), 200);
    LEAVE proc;
  END IF;
  COMMIT;
  SET p_msg = CONCAT('借阅成功（book_id=', p_book_id, '，剩余库存=', v_stock - 1, '）');
END$$

/* ============================ 六、触发器（7项） ============================ */

/* 6.1 新增借阅后库存自动减 1 */
DROP TRIGGER IF EXISTS `trg_auto_borrow`$$
CREATE TRIGGER `trg_auto_borrow` AFTER INSERT ON `book_borrow`
FOR EACH ROW
BEGIN
  UPDATE `book` SET `stock` = `stock` - 1 WHERE `book_id` = NEW.`book_id`;
END$$

/* 6.2 库存为 0 时拒绝新增借阅 */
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

/* 6.3 还书前校验：只有“未归还”的借阅可以归还，日期不得早于借阅日 */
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

/* 6.4 还书登记成功后库存加 1，借阅状态改为已归还 */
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

/* 6.5 遗失登记前校验：只有“未归还”的借阅可以登记遗失 */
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

/* 6.6 遗失登记成功后状态改为遗失；借出时库存已减 1，遗失不再加回 */
DROP TRIGGER IF EXISTS `trg_auto_lose`$$
CREATE TRIGGER `trg_auto_lose` AFTER INSERT ON `book_lose`
FOR EACH ROW
BEGIN
  UPDATE `book_borrow` SET `borrow_status` = 2 WHERE `borrow_id` = NEW.`borrow_id`;
END$$

/* 6.7 图书定价变化时写入审计日志 */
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
/* ============================ 七、初始化后自检 ============================ */
SELECT '初始化完成' AS step, DATABASE() AS db_name, @@character_set_database AS charset;
SELECT COUNT(*) AS base_table_count FROM information_schema.tables WHERE table_schema='books' AND table_type='BASE TABLE';
SELECT COUNT(*) AS view_count FROM information_schema.views WHERE table_schema='books';
SELECT (SELECT COUNT(*) FROM `dept`)          AS dept_rows,
       (SELECT COUNT(*) FROM `role`)          AS role_rows,
       (SELECT COUNT(*) FROM `user`)          AS user_rows,
       (SELECT COUNT(*) FROM `book_classify`) AS classify_rows,
       (SELECT COUNT(*) FROM `book`)          AS book_rows,
       (SELECT COUNT(*) FROM `book_borrow`)   AS borrow_rows,
       (SELECT COUNT(*) FROM `book_return`)   AS return_rows,
       (SELECT COUNT(*) FROM `book_appoint`)  AS appoint_rows,
       (SELECT COUNT(*) FROM `book_lose`)     AS lose_rows,
       (SELECT COUNT(*) FROM `price_log`)     AS price_log_rows;
