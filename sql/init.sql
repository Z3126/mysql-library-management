/* =============================================================================
   图书管理系统 · 安全初始化入口（不删除数据库、不清空已有数据）
   适用：MySQL 8.0 / MariaDB 10.11，InnoDB，utf8mb4，数据库名 books

   执行方式（必须在仓库根目录执行，脚本内的 SOURCE 路径相对于当前工作目录）：
     mysql --protocol=TCP -u root -p --default-character-set=utf8mb4 < sql/init.sql
   Windows cmd 同样可用：
     mysql --protocol=TCP -u root -p --default-character-set=utf8mb4 < sql\init.sql

   安全语义：
     - 建库可选：CREATE DATABASE IF NOT EXISTS，库已存在就沿用，不删除、不重建。
     - 建表：CREATE TABLE IF NOT EXISTS，不执行 DROP TABLE / TRUNCATE / DELETE。
     - 示例数据（seed.sql）：只在 dept 表为空的全新库写入；已有数据时整段跳过，不覆盖。
     - 视图 / 函数 / 存储过程 / 触发器：按本仓库当前定义重建（CREATE OR REPLACE 或
       DROP ... IF EXISTS 后 CREATE），只覆盖同名程序对象，不触碰表中的数据。
     - 因此本脚本可重复执行。需要“清空并重建本地课程库”时请使用 sql/reset.sql（仅限本地课程环境）。

   载入顺序（本脚本内部已按此顺序 SOURCE）：
     tables.sql → seed.sql → views.sql → functions.sql → procedures.sql → triggers.sql → check.sql
   注意 seed.sql 必须在 triggers.sql 之前：示例数据按最终状态直接写入历史记录，
   触发器创建后再写会被当作新借阅/归还处理。
   ============================================================================= */

CREATE DATABASE IF NOT EXISTS `books` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE `books`;

SOURCE sql/tables.sql;
SOURCE sql/seed.sql;
SOURCE sql/views.sql;
SOURCE sql/functions.sql;
SOURCE sql/procedures.sql;
SOURCE sql/triggers.sql;
SOURCE sql/check.sql;
