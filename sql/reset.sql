/* =============================================================================
   !!! 仅限本地课程 / 专用测试实例 !!!
   本文件是重置入口的“安全说明页”，故意不包含任何可执行的 DROP DATABASE / SOURCE 语句：
   即使被误喂给 mysql / mariadb 客户端，也只会输出提示，不会删除任何数据库或数据。

   真正的重置逻辑只存在于 tools/db_runner.py，并带两道真实护栏：
     1) 必须显式传入 --reset-local-books 才会执行；缺少旗标直接拒绝，不连接数据库、不删库。
     2) 目标主机必须是本机回环地址（127.0.0.1 / localhost / ::1）；指向其他主机会被拒绝。
   它会 DROP DATABASE IF EXISTS `books` 后重建并写入示例数据；只允许在没有需要保留数据的
   本机课程 / 专用测试实例上使用。不要对共享、生产、或存有任何需要保留数据的实例执行。

   执行方式（任意工作目录均可）：
     python tools/db_runner.py reset --reset-local-books
   只想安全初始化或保留已有数据：
     python tools/db_runner.py init

   载入顺序：tables.sql → seed.sql → views.sql → functions.sql → procedures.sql → triggers.sql → check.sql
   ============================================================================= */

SELECT '未执行任何操作：本文件只是安全说明；重置请显式运行 python tools/db_runner.py reset --reset-local-books（仅限本机课程/测试实例）' AS reset_guard;
