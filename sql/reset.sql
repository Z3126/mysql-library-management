/* =============================================================================
   !!! 仅限本地课程环境，执行前确认库名 !!!
   !!! 仅限本地课程环境，执行前确认库名 !!!
   !!! 仅限本地课程环境，执行前确认库名 !!!

   本脚本第一条可执行语句是：
       DROP DATABASE IF EXISTS `books`;
   它会删除整个 books 数据库（全部表、数据、视图、程序对象），然后重新创建并写入示例数据。
   只允许在本地课程 / 专用测试实例上使用；不要对共享、生产、或存有任何需要保留数据的实例执行，
   也不要把库名改成别的业务库名。只想安全初始化或保留已有数据，请执行 sql/init.sql。

   执行方式（必须在仓库根目录执行，脚本内的 SOURCE 路径相对于当前工作目录）：
     mysql --protocol=TCP -u root -p --default-character-set=utf8mb4 < sql/reset.sql

   载入顺序：tables.sql → seed.sql → views.sql → functions.sql → procedures.sql → triggers.sql → check.sql
   ============================================================================= */

DROP DATABASE IF EXISTS `books`;
CREATE DATABASE `books` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
USE `books`;

SOURCE sql/tables.sql;
SOURCE sql/seed.sql;
SOURCE sql/views.sql;
SOURCE sql/functions.sql;
SOURCE sql/procedures.sql;
SOURCE sql/triggers.sql;
SOURCE sql/check.sql;
