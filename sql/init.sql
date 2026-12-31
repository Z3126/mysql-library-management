/* =============================================================================
   图书管理系统 · 安全初始化说明（本文件不再用 SOURCE 相对路径，也不删除任何数据）
   适用：MySQL 8.0 / MariaDB 10.11，InnoDB，utf8mb4，数据库名 books

   推荐执行方式（任意工作目录均可，跨平台且不依赖客户端 SOURCE）：
     python tools/db_runner.py init
   连接参数通过环境变量 MYSQL_HOST / MYSQL_PORT / MYSQL_USER / MYSQL_PWD / MYSQL_BIN 配置；
   db_runner.py 会把 sql/ 下的脚本按下列顺序拼接后经标准输入交给 mysql / mariadb 客户端执行，
   并在会话开始设置显式 sql_mode。

   安全语义（由 db_runner.py init 实现）：
     - 建库可选：CREATE DATABASE IF NOT EXISTS，库已存在就沿用，不删除、不重建。
     - 建表：CREATE TABLE IF NOT EXISTS，不执行 DROP TABLE / TRUNCATE / DELETE。
     - 示例数据（seed.sql）：只在 dept 表为空的全新库写入；已有数据时整段跳过，不覆盖。
     - 视图 / 函数 / 存储过程 / 触发器：按本仓库当前定义重建（CREATE OR REPLACE 或
       DROP ... IF EXISTS 后 CREATE），只覆盖同名程序对象，不触碰表中的数据。
     - 已存在的旧结构库不会被自动改列/加约束：升级请先执行
       sql/migrations/20261231_audit_hardening.sql，或使用重置入口重建测试专用库。
     - 需要“清空并重建本机课程/测试库”时使用 python tools/db_runner.py reset --reset-local-books
       （必须显式确认旗标且目标主机必须是本机回环地址）。

   载入顺序：tables.sql → seed.sql → views.sql → functions.sql → procedures.sql → triggers.sql → check.sql
   注意 seed.sql 必须在 triggers.sql 之前：示例数据按最终状态直接写入历史记录，
   触发器创建后再写会被当作新借阅/归还处理。

   如果直接通过客户端执行本文件，只会输出下面的提示，不会修改数据库：
   ============================================================================= */

SELECT '请使用 python tools/db_runner.py init 初始化（本文件只含提示，不执行任何建表或数据修改）' AS init_hint;
