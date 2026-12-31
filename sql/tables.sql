/* =============================================================================
   图书管理系统 · 表与约束
   说明：只创建缺失的表（CREATE TABLE IF NOT EXISTS），不删除、不清空任何已有表。
   外键统一显式 ON DELETE RESTRICT：被引用的父记录不能直接删除。
   本文件由 tools/db_runner.py 按顺序载入，也可单独执行（先 USE books）。
   说明：CREATE TABLE IF NOT EXISTS 只对全新库建表；已有旧库升级请使用
   sql/migrations/20261231_audit_hardening.sql（一次性迁移）。
   ============================================================================= */

SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

USE `books`;

/* 1. 部门表 dept */
CREATE TABLE IF NOT EXISTS `dept` (
  `dept_id`   INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '部门编号',
  `dept_name` VARCHAR(50)  NOT NULL                COMMENT '部门名称',
  `remark`    VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`dept_id`),
  UNIQUE KEY `uk_dept_name` (`dept_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='部门表';

/* 2. 角色表 role */
CREATE TABLE IF NOT EXISTS `role` (
  `role_id`    INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '角色编号',
  `role_name`  VARCHAR(30)  NOT NULL                COMMENT '角色名称',
  PRIMARY KEY (`role_id`),
  UNIQUE KEY `uk_role_name` (`role_name`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='角色表';

/* 3. 用户表 user */
CREATE TABLE IF NOT EXISTS `user` (
  `user_id`     INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '用户编号',
  `user_name`   VARCHAR(30)  NOT NULL                COMMENT '姓名',
  `login_name`  VARCHAR(30)  NOT NULL                COMMENT '登录名',
  `gender`      CHAR(1)      DEFAULT NULL            COMMENT '性别(男/女)',
  `dept_id`     INT UNSIGNED DEFAULT NULL            COMMENT '所属部门',
  `role_id`     INT UNSIGNED NOT NULL                COMMENT '所属角色',
  `create_time` DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  PRIMARY KEY (`user_id`),
  UNIQUE KEY `uk_login_name` (`login_name`),
  KEY `idx_user_dept` (`dept_id`),
  KEY `idx_user_role` (`role_id`),
  CONSTRAINT `fk_user_dept` FOREIGN KEY (`dept_id`) REFERENCES `dept` (`dept_id`) ON DELETE RESTRICT,
  CONSTRAINT `fk_user_role` FOREIGN KEY (`role_id`) REFERENCES `role` (`role_id`) ON DELETE RESTRICT,
  CONSTRAINT `chk_user_gender` CHECK (`gender` IN ('男', '女') OR `gender` IS NULL)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='用户表';

/* 4. 图书分类表 book_classify（父子层级；parent_id 为 NULL 表示顶级分类） */
CREATE TABLE IF NOT EXISTS `book_classify` (
  `classify_id`   INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '分类编号',
  `classify_name` VARCHAR(50)  NOT NULL                COMMENT '分类名称',
  `parent_id`     INT UNSIGNED DEFAULT NULL            COMMENT '父分类编号(NULL为顶级)',
  `remark`        VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`classify_id`),
  UNIQUE KEY `uk_classify_name` (`classify_name`),
  KEY `idx_classify_parent` (`parent_id`),
  CONSTRAINT `fk_classify_parent` FOREIGN KEY (`parent_id`) REFERENCES `book_classify` (`classify_id`) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书分类表';

/* 5. 图书表 book */
CREATE TABLE IF NOT EXISTS `book` (
  `book_id`     INT UNSIGNED  NOT NULL AUTO_INCREMENT COMMENT '图书编号',
  `book_name`   VARCHAR(100)  NOT NULL                COMMENT '书名',
  `author`      VARCHAR(50)   NOT NULL                COMMENT '作者',
  `price`       DECIMAL(10,2) NOT NULL                COMMENT '定价',
  `has_cd`      TINYINT       NOT NULL DEFAULT 0      COMMENT '是否有光盘 0无 1有',
  `publisher`   VARCHAR(50)   DEFAULT NULL            COMMENT '出版社',
  `classify_id` INT UNSIGNED  NOT NULL                COMMENT '所属分类',
  `total`       INT           NOT NULL DEFAULT 0      COMMENT '馆藏总数量',
  `stock`       INT           NOT NULL DEFAULT 0      COMMENT '可借库存在架数量（total − 未归还借阅数）',
  `isbn`        VARCHAR(20)   DEFAULT NULL            COMMENT 'ISBN',
  `create_time` DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
  `remark`      VARCHAR(100)  DEFAULT NULL            COMMENT '备注',
  `is_archived` TINYINT       NOT NULL DEFAULT 0      COMMENT '归档标记 0在架 1已归档(软删除)',
  PRIMARY KEY (`book_id`),
  UNIQUE KEY `uk_book_isbn` (`isbn`),
  KEY `idx_book_classify` (`classify_id`),
  CONSTRAINT `fk_book_classify` FOREIGN KEY (`classify_id`) REFERENCES `book_classify` (`classify_id`) ON DELETE RESTRICT,
  CONSTRAINT `chk_book_price` CHECK (`price` >= 0),
  CONSTRAINT `chk_book_stock` CHECK (`stock` >= 0 AND `stock` <= `total`),
  CONSTRAINT `chk_book_cd` CHECK (`has_cd` IN (0, 1)),
  CONSTRAINT `chk_book_archived` CHECK (`is_archived` IN (0, 1))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书表';

/* 6. 借阅表 book_borrow
   库存口径（在架模型）：book.total = 馆藏总册数（含借出未还，遗失时扣减）；
   book.stock = 在架可借册数 = book.total − 该图书 borrow_status=0 的未归还行数。
   status=2（已遗失）既不计入在架库存，也已从 total 扣减，因此不参与 stock 公式。
   新增借阅行减 stock；状态只能由 book_return / book_lose 的写入触发流转，直接改状态或删除借阅行会被触发器拒绝。
   唯一活跃约束：同一 user_id + book_id 至多一条 borrow_status IN (0,2) 的行；已还(status=1)历史不限，
   归还后可以再次借阅并保留全部历史。生成列 active_key 为 1（活跃）或 NULL（已还），NULL 不参与唯一冲突。 */
CREATE TABLE IF NOT EXISTS `book_borrow` (
  `borrow_id`     INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '借阅编号',
  `user_id`       INT UNSIGNED NOT NULL                COMMENT '借阅人',
  `book_id`       INT UNSIGNED NOT NULL                COMMENT '图书编号',
  `borrow_date`   DATE         NOT NULL                COMMENT '借阅日期',
  `due_date`      DATE         NOT NULL                COMMENT '应归还日期(借期30天)',
  `borrow_status` TINYINT      NOT NULL DEFAULT 0      COMMENT '状态 0未还 1已还 2遗失',
  `remark`        VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  `active_key`    TINYINT GENERATED ALWAYS AS (IF(`borrow_status` IN (0, 2), 1, NULL)) STORED COMMENT '活跃借阅标记：未还/遗失为1，已还为NULL，用于唯一约束',
  PRIMARY KEY (`borrow_id`),
  UNIQUE KEY `uk_borrow_active` (`user_id`, `book_id`, `active_key`),
  KEY `idx_borrow_user` (`user_id`),
  KEY `idx_borrow_book` (`book_id`),
  CONSTRAINT `fk_borrow_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`user_id`) ON DELETE RESTRICT,
  CONSTRAINT `fk_borrow_book` FOREIGN KEY (`book_id`) REFERENCES `book` (`book_id`) ON DELETE RESTRICT,
  CONSTRAINT `chk_borrow_status` CHECK (`borrow_status` IN (0, 1, 2)),
  CONSTRAINT `chk_borrow_dates` CHECK (`due_date` >= `borrow_date`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='借阅登记表';

/* 7. 还书表 book_return */
CREATE TABLE IF NOT EXISTS `book_return` (
  `return_id`   INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '还书编号',
  `borrow_id`   INT UNSIGNED NOT NULL                COMMENT '对应借阅编号',
  `return_date` DATE         NOT NULL                COMMENT '实际归还日期',
  `operator`    VARCHAR(30)  DEFAULT NULL            COMMENT '经办人',
  `remark`      VARCHAR(100) DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`return_id`),
  UNIQUE KEY `uk_return_borrow` (`borrow_id`),
  CONSTRAINT `fk_return_borrow` FOREIGN KEY (`borrow_id`) REFERENCES `book_borrow` (`borrow_id`) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='还书登记表';

/* 8. 预约表 book_appoint */
CREATE TABLE IF NOT EXISTS `book_appoint` (
  `appoint_id`     INT UNSIGNED NOT NULL AUTO_INCREMENT COMMENT '预约编号',
  `user_id`        INT UNSIGNED NOT NULL                COMMENT '预约人',
  `book_id`        INT UNSIGNED NOT NULL                COMMENT '预约图书',
  `appoint_time`   DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '预约时间',
  `appoint_status` TINYINT      NOT NULL DEFAULT 0      COMMENT '状态 0预约中 1已完成 2已取消',
  PRIMARY KEY (`appoint_id`),
  KEY `idx_appoint_user` (`user_id`),
  KEY `idx_appoint_book` (`book_id`),
  CONSTRAINT `fk_appoint_user` FOREIGN KEY (`user_id`) REFERENCES `user` (`user_id`) ON DELETE RESTRICT,
  CONSTRAINT `fk_appoint_book` FOREIGN KEY (`book_id`) REFERENCES `book` (`book_id`) ON DELETE RESTRICT,
  CONSTRAINT `chk_appoint_status` CHECK (`appoint_status` IN (0, 1, 2))
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='借阅预约表';

/* 9. 遗失表 book_lose */
CREATE TABLE IF NOT EXISTS `book_lose` (
  `lose_id`          INT UNSIGNED  NOT NULL AUTO_INCREMENT COMMENT '遗失编号',
  `borrow_id`        INT UNSIGNED  NOT NULL                COMMENT '对应借阅编号',
  `lose_date`        DATE          NOT NULL                COMMENT '遗失登记日期',
  `compensate`       DECIMAL(10,2) NOT NULL DEFAULT 0.00    COMMENT '赔偿金额',
  `remark`           VARCHAR(100)  DEFAULT NULL            COMMENT '备注',
  PRIMARY KEY (`lose_id`),
  UNIQUE KEY `uk_lose_borrow` (`borrow_id`),
  CONSTRAINT `fk_lose_borrow` FOREIGN KEY (`borrow_id`) REFERENCES `book_borrow` (`borrow_id`) ON DELETE RESTRICT,
  CONSTRAINT `chk_lose_compensate` CHECK (`compensate` >= 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书遗失登记表';

/* 10. 图书价格变更审计表 price_log */
CREATE TABLE IF NOT EXISTS `price_log` (
  `log_id`      INT UNSIGNED  NOT NULL AUTO_INCREMENT COMMENT '日志编号',
  `book_id`     INT UNSIGNED  NOT NULL                COMMENT '图书编号',
  `old_price`   DECIMAL(10,2) NOT NULL                COMMENT '原价',
  `new_price`   DECIMAL(10,2) NOT NULL                COMMENT '新价',
  `change_time` DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '修改时间',
  PRIMARY KEY (`log_id`),
  KEY `idx_log_book` (`book_id`),
  CONSTRAINT `fk_price_log_book` FOREIGN KEY (`book_id`) REFERENCES `book` (`book_id`) ON DELETE RESTRICT
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='图书价格变更审计日志';
