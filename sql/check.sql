/* =============================================================================
   图书管理系统 · 初始化后自检（只读）
   输出对象数量与各表示例行数；由 init.sql / reset.sql 在最后载入。
   ============================================================================= */

SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

USE `books`;

SELECT '初始化完成' AS step, DATABASE() AS db_name, @@character_set_database AS charset;
SELECT COUNT(*) AS base_table_count FROM information_schema.tables WHERE table_schema = DATABASE() AND table_type = 'BASE TABLE';
SELECT COUNT(*) AS view_count FROM information_schema.views WHERE table_schema = DATABASE();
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
