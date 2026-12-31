# 数据库对象速查

数据库名 `books`，存储引擎 InnoDB，字符集 `utf8mb4`。可执行定义在 [`../sql/tables.sql`](../sql/tables.sql)、[`../sql/seed.sql`](../sql/seed.sql)、[`../sql/views.sql`](../sql/views.sql)、[`../sql/functions.sql`](../sql/functions.sql)、[`../sql/procedures.sql`](../sql/procedures.sql)、[`../sql/triggers.sql`](../sql/triggers.sql)。入口是 [`../tools/db_runner.py`](../tools/db_runner.py)：`init` 保留已有数据，`reset --reset-local-books` 仅用于本机课程/测试库。`sql/init.sql` 与 `sql/reset.sql` 只是安全说明页，直接交给客户端不会建表或删库。

## 表（10 张）

| 表 | 字段 | 说明 |
| --- | --- | --- |
| `dept` | `dept_id` PK, `dept_name` UNIQUE, `remark` | 部门 |
| `role` | `role_id` PK, `role_name` UNIQUE | 角色名称；不再保存装饰性的权限字符串，本项目不做鉴权 |
| `user` | `user_id` PK, `user_name`, `login_name` UNIQUE, `gender`, `dept_id` FK, `role_id` FK, `create_time` | 读者资料；`gender` 只能是“男/女”或 NULL。表内不保存口令哈希、证件号、手机号；认证与个人敏感信息由专门的身份系统负责 |
| `book_classify` | `classify_id` PK, `classify_name` UNIQUE, `parent_id` FK 可空, `remark` | 图书分类；`parent_id IS NULL` 表示顶级，非空必须是已存在的分类（`fk_classify_parent`，`ON DELETE RESTRICT`） |
| `book` | `book_id` PK, `book_name`, `author`, `price`, `has_cd`, `publisher`, `classify_id` FK, `total`, `stock`, `isbn` UNIQUE, `is_archived`, `create_time`, `remark` | `has_cd` 只能 0/1；`price ≥ 0`；`0 ≤ stock ≤ total`；`is_archived` 只能 0/1，1 表示软归档（软删除） |
| `price_log` | `log_id` PK, `book_id` FK, `old_price`, `new_price`, `change_time` | 定价变化审计；`UPDATE price` 实际变化时记录；被审计图书不能直接删除 |
| `book_borrow` | `borrow_id` PK, `user_id` FK, `book_id` FK, `borrow_date`, `due_date`, `borrow_status`, `remark`, `active_key` 生成列 | 状态 `0=未归还`、`1=已归还`、`2=已遗失`。`due_date` 必须恰好等于 `borrow_date + 30 天`；`active_key = IF(borrow_status IN (0,2), 1, NULL)`，唯一索引 `uk_borrow_active (user_id, book_id, active_key)` 保证同一用户同一本书最多一条未还或遗失记录，已还记录不参与冲突，可再次借阅并保留全部历史 |
| `book_return` | `return_id` PK, `borrow_id` FK UNIQUE, `return_date`, `operator`, `remark` | 一条借阅至多一条归还记录；写入前校验未归还且日期不早于借出日，写入后库存 +1、状态改为已归还 |
| `book_lose` | `lose_id` PK, `borrow_id` FK UNIQUE, `lose_date`, `compensate`, `remark` | 一条借阅至多一条遗失记录；`compensate ≥ 0`；写入前校验未归还且日期不早于借出日，写入后状态改为已遗失、**`book.total` 减 1**（`stock` 不变，库存口径保持守恒；`total` 不足时拒绝而不是下溢） |
| `book_appoint` | `appoint_id` PK, `user_id` FK, `book_id` FK, `appoint_time`, `appoint_status` | **实验性表**：只保证状态取值 0/1/2 合法，仅为课程练习保留。数据库不提供预约状态机：没有预约相关触发器或存储过程，不会因借出/归还自动改预约，也不提供取消/过期/通知流程 |

## 外键（11 条，全部显式 ON DELETE RESTRICT）

| 约束 | 子表.列 → 父表.列 |
| --- | --- |
| `fk_user_dept` | `user.dept_id` → `dept.dept_id` |
| `fk_user_role` | `user.role_id` → `role.role_id` |
| `fk_classify_parent` | `book_classify.parent_id` → `book_classify.classify_id`（自引用） |
| `fk_book_classify` | `book.classify_id` → `book_classify.classify_id` |
| `fk_borrow_user` | `book_borrow.user_id` → `user.user_id` |
| `fk_borrow_book` | `book_borrow.book_id` → `book.book_id` |
| `fk_return_borrow` | `book_return.borrow_id` → `book_borrow.borrow_id` |
| `fk_appoint_user` | `book_appoint.user_id` → `user.user_id` |
| `fk_appoint_book` | `book_appoint.book_id` → `book.book_id` |
| `fk_lose_borrow` | `book_lose.borrow_id` → `book_borrow.borrow_id` |
| `fk_price_log_book` | `price_log.book_id` → `book.book_id` |

被引用的父记录不能删除（errno 1451）；向子表写入不存在的父键失败（errno 1452）。MySQL 可能把显式 `RESTRICT` 在元数据中报告为等价的 `NO ACTION`；源码里 11 条全部显式写了 `ON DELETE RESTRICT`。

## 显式 CHECK（9 个）

| 约束 | 规则 |
| --- | --- |
| `chk_user_gender` | `gender IN ('男','女') OR gender IS NULL` |
| `chk_book_price` | `price >= 0` |
| `chk_book_stock` | `stock >= 0 AND stock <= total` |
| `chk_book_cd` | `has_cd IN (0,1)` |
| `chk_book_archived` | `is_archived IN (0,1)` |
| `chk_borrow_status` | `borrow_status IN (0,1,2)` |
| `chk_borrow_dates` | `due_date >= borrow_date` |
| `chk_appoint_status` | `appoint_status IN (0,1,2)` |
| `chk_lose_compensate` | `compensate >= 0` |

`book_return.borrow_id` 与 `book_lose.borrow_id` 的唯一约束阻止同一借阅登记两条同类记录；`uk_borrow_active` 是部分唯一语义的生成列唯一索引。

## 库存口径与防绕过

`book.stock = book.total − 该图书 borrow_status IN (0, 2) 的借阅行数`：未归还和已遗失都占用馆藏，已归还释放库存。遗失时 `total` 与占用数同时减 1，所以口径保持成立；`stock` 本来就是减过的，不再变动。

- 新增借阅：`trg_before_borrow_check` 依次拒绝已归档图书、库存不足、以及 `due_date <> borrow_date + INTERVAL 30 DAY`（SQLSTATE 45000）；`trg_auto_borrow` 扣减库存 1。归档图书也被存储过程拦截。
- 归还：写入 `book_return`（校验未归还、日期），`trg_auto_return` 库存 +1 并把状态 `0→1`。
- 遗失：写入 `book_lose`（校验未归还、日期），`trg_auto_lose` 锁行读取 `book.total`，为 NULL 或小于 1 时 SIGNAL 拒绝（`total` 不下溢），否则 `total−1` 并把状态 `0→2`，`stock` 不变。
- `trg_borrow_status_guard`（BEFORE UPDATE `book_borrow`）：任何直接状态更新都被拒绝，只放行归还/遗失 AFTER INSERT 触发器内部的那一次 `0→1`（已存在 `book_return` 行）或 `0→2`（已存在 `book_lose` 行）；同时禁止修改 `user_id` / `book_id`。
- `trg_borrow_delete_guard`（BEFORE DELETE `book_borrow`）：拒绝删除任何借阅记录，历史必须保留。
- 软归档：`CALL p_archive_book(book_id, @msg)` 在图书不存在、已归档或仍有 `borrow_status=0` 的借阅时拒绝并写入原因，否则把 `is_archived` 置 1。归档不删除任何行，历史借阅/归还/遗失与外键继续保留；只读视图 `v_book_hot`、`v_classify_assets` 及报表口径排除归档图书，直接借阅被触发器与 `p_borrow_transaction` 拒绝。显式 `UPDATE book SET is_archived=0` 可恢复上架（恢复前应确认库存等业务条件）。
- 以上守卫只保护借阅状态、借阅行与归档入口；`book.stock` / `book.total` 仍是可写的馆藏管理字段，直接改数值没有额外触发器拦截，CHECK 只约束 `0 ≤ stock ≤ total`。

## 视图（10 个，全部 SQL SECURITY INVOKER，定义者随安装账号）

所有视图都显式声明 `SQL SECURITY INVOKER`，以调用者权限读取基表；`DEFINER` 记录安装时的执行账号（由 `CURRENT_USER` 决定，无硬编码账号、无 SUPER 依赖）。只要调用者对 `books` 有 SELECT 权限即可读取，默认库不一定是 `books`，可跨库 `SELECT * FROM books.v_x`。不提供任何视图级凭据脱敏：用户表已不保存口令与个人敏感字段。

| 视图 | 输出与用途 |
| --- | --- |
| `v_user_safe_info` | 用户、部门、角色、创建时间（仅业务字段） |
| `user_info_view` | `user_id,user_name,login_name,dept_name,role_name` |
| `user_book_borrow_view` | 用户、图书、出版社、借出日、归还日（LEFT JOIN，保留未归还记录） |
| `user_book_return_view` | 只展示已产生归还记录的用户与图书 |
| `v_borrow_info` | 借阅号、用户、图书、日期、可读状态文本 |
| `v_overdue_records` | **仅以 `due_date` 判定**：`borrow_status = 0 AND due_date < CURDATE()`，输出 `overdue_days = DATEDIFF(CURDATE(), due_date)`；`due_date` 已是借出日 + 30 天，不再做第二次“+30 天”阈值 |
| `v_user_borrow_stats` | 每位用户的总借阅次数，含次数为 0 的读者 |
| `v_book_hot` | 每本在架图书（`is_archived = 0`）的借阅次数，含从未借出的在架图书；归档图书不出现 |
| `v_top_reader` | 用窗口函数 `DENSE_RANK() OVER (ORDER BY borrow_count DESC)` 取 `rank_no <= 3`，并列名次全部保留且计数为密集排名（不跳号），同排名按 `user_id` 升序输出 |
| `v_classify_assets` | 按**直属分类**（`k.classify_id = c.classify_id AND k.is_archived = 0`）统计图书种类、库存册数、`price × stock` 金额；不做父/子重复汇总，各分类金额之和等于在架图书总金额 |

## 函数（4 个，全部 SQL SECURITY INVOKER）

| 函数 | 返回 | 规则 |
| --- | --- | --- |
| `f_calc_fine(p_borrow_date, p_return_date)` | `DECIMAL(10,2)` | 应还日期按借出日 + 30 天；逾期天数最大为 0；1–10 天部分 0.5 元/天，11–30 天部分 1 元/天，超过 30 天部分 2 元/天，分段累计；`return_date=NULL` 用 `CURDATE()` |
| `f_calc_deposit(p_book_id)` | `DECIMAL(10,2)` | 定价 × 1.5；不存在返回 0.00 |
| `f_get_borrow_count(p_user_id)` | `INT` | 该用户全部借阅记录数 |
| `f_is_overdue(p_borrow_id)` | `INT` | 未归还且当前日期大于应还日返回逾期天数，否则 0 |

滞纳金示例：逾期 0/1/10/11/30/31 天分别为 0、0.50、5、6、25、27 元。

## 存储过程（6 个，全部 SQL SECURITY INVOKER）

| 过程 | 说明 |
| --- | --- |
| `p_borrow_transaction(IN p_user_id, IN p_book_id, OUT p_msg)` | 借书步骤，**不含任何事务控制语句**：对图书行 `SELECT ... FOR UPDATE`，校验存在性、归档与库存，写入借阅单（触发器再校验 30 天借期并扣库存）；失败消息写入 `p_msg`（“借阅失败：…”）；成功以“借阅成功”开头 |
| `p_archive_book(IN p_book_id, OUT p_msg)` | 软归档入口；拒绝不存在、已归档、仍有未归还借阅的图书；成功后返回“归档成功（book_id=…）” |
| `p_generate_report()` | 游标遍历分类，只按直属且在架的图书统计，输出 `分类：名称 | 种类数：N | 总资产：￥金额`，与 `v_classify_assets` 同口径 |
| `p_top_reader_report()` | 游标遍历 `v_top_reader`，按 `rank_no, user_id` 输出 `第N名 | 姓名：… | 借阅次数：…`；并列同排名会输出多行相同名次 |
| `p_overdue_users()` | 游标遍历未还记录，用 `f_calc_fine(borrow_date,NULL)` 只输出当前产生正滞纳金的记录 |
| `p_book_lose_report()` | 游标输出遗失赔偿报表 |

报表过程通过多个 `SELECT` 结果集返回文本行，没有临时报表表。

### 调用方掌控事务

```sql
START TRANSACTION;
CALL p_borrow_transaction(1, 1, @msg);
SELECT @msg;
-- @msg 以“借阅成功”开头就 COMMIT，否则 ROLLBACK
COMMIT;   -- 或 ROLLBACK;
```

过程内没有 `START TRANSACTION` / `COMMIT` / `ROLLBACK`；`CONTINUE HANDLER FOR SQLEXCEPTION` 只记录 `MESSAGE_TEXT`。失败语句本身回滚，调用方仍需按失败消息 `ROLLBACK` 以撤销本事务更早的修改并释放行锁。Python 示例见 [`../examples/borrow_transaction_demo.py`](../examples/borrow_transaction_demo.py)。并发抢最后一本时 `FOR UPDATE` 串行化校验，只有一个成功。`autocommit=1` 下单条 `CALL` 成功会立即提交，调用方应在自己的事务里调用。

## 触发器（9 个，全部 DEFINER=CURRENT_USER + SQL SECURITY INVOKER）

| 触发器 | 时机 / 表 | 行为 |
| --- | --- | --- |
| `trg_before_borrow_check` | BEFORE INSERT `book_borrow` | 已归档拒绝；库存 < 1 拒绝；`due_date` 不等于 `borrow_date + 30 天` 拒绝（SIGNAL 45000） |
| `trg_auto_borrow` | AFTER INSERT `book_borrow` | 目标图书库存 −1 |
| `trg_borrow_status_guard` | BEFORE UPDATE `book_borrow` | 拒绝直接改状态；只放行归还/遗失登记触发的 `0→1` / `0→2`；拒绝改 `user_id` / `book_id`；允许改 `remark` |
| `trg_borrow_delete_guard` | BEFORE DELETE `book_borrow` | 拒绝删除任何借阅记录 |
| `trg_before_return_check` | BEFORE INSERT `book_return` | 借阅必须存在、当前未归还、归还日不早于借出日 |
| `trg_auto_return` | AFTER INSERT `book_return` | 对应图书库存 +1、借阅状态改为已归还（0→1） |
| `trg_before_lose_check` | BEFORE INSERT `book_lose` | 借阅必须存在、当前未归还、遗失日不早于借出日 |
| `trg_auto_lose` | AFTER INSERT `book_lose` | 锁定图书行，校验 `total` 足够后 `total−1`；借阅状态改为已遗失（0→2）；不恢复 `stock` |
| `trg_update_price_log` | AFTER UPDATE `book` | `price` 实际变化时记录旧值、新值、时间 |

注意（MySQL/MariaDB 限制）：触发器里更新 `book_borrow` 时，调用语句本身不能已经读取/修改该表。例如 `INSERT INTO book_lose(...) SELECT ... FROM book_borrow` 会因错误 1442 失败；归还/遗失应像存储过程与业务代码那样先取出 `borrow_id`，再用 `VALUES` 插入。

## 入口脚本、权限与迁移

| 对象 | 语义 |
| --- | --- |
| `tools/db_runner.py init` | 设置显式 `sql_mode`；`CREATE DATABASE IF NOT EXISTS`；`CREATE TABLE IF NOT EXISTS`；示例数据仅在 `dept` 为空的新库写入；重建视图/函数/过程/触发器；不删库、不删表、不清数据。**不改已有表结构** |
| `tools/db_runner.py reset` | 只有在显式 `--reset-local-books` 且主机为回环地址（127.0.0.1 / localhost / ::1）时才执行；缺任一条件在连接前拒绝并返回非零。之后 `DROP DATABASE IF EXISTS books` 并重建 |
| `sql/init.sql` / `sql/reset.sql` | 仅安全说明页与提示 `SELECT`，无任何删库或建表动作；被直接喂给客户端不会改数据 |
| `sql/migrations/20261231_audit_hardening.sql` | 旧版结构库的在线升级脚本（保留数据）；老库若无法直接迁移，用专用测试库 `reset` 重建 |

- 载入顺序：`tables → seed → views → functions → procedures → triggers → check`。`seed` 必须在 `triggers` 之前（示例历史按最终状态写入）。重复 `init` 不删除已有数据、不重复插入示例数据，只替换同名程序对象。
- 显式 SQL 模式（runner、测试连接、各 SQL 文件）：`STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION`。
- 最小权限账号：`python tools/install_app_user.py --app-user library_app --app-host %`（口令取自 `APP_DB_PASSWORD` 或 `--app-password`，至少 8 字符）。脚本授予 `books.*` 的 `SELECT, INSERT, UPDATE, DELETE` 与每个例程的 `EXECUTE`，并先撤销旧授权；不授予 DDL、`GRANT OPTION`、`FILE`、`SUPER`。INVOKER 视图以调用者权限读基表，需要表的 SELECT；INVOKER 过程/函数需要调用者的 EXECUTE。可重复执行。
- 迁移脚本会重建程序对象以去掉对旧安装者的依赖；执行迁移的账号必须能 ALTER 表并创建例程。

## 兼容性

- 目标：MySQL 8.0 与 MariaDB 10.11，InnoDB，`utf8mb4`。本机 Windows 在 MariaDB 10.11.10 上跑真实集成测试；MySQL 8.0 由 `.github/workflows/database.yml` 的 `mysql:8.0` 服务容器运行 `python tools/db_runner.py init` 与测试套件，结果以 Actions 记录为准。
- 客户端通过标准输入接收 SQL（无相对路径依赖），测试用 `MYSQL_BIN` 跨平台调用 `mysql` / `mariadb`；PyMySQL 连接 MySQL 8 的 `caching_sha2_password` 需要 `cryptography`（见 `requirements-dev.txt`）。
