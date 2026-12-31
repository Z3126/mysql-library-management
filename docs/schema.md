# 数据库对象速查

数据库名 `books`，存储引擎 InnoDB，字符集 `utf8mb4`。完整可执行定义在 [`../sql/tables.sql`](../sql/tables.sql)、[`../sql/views.sql`](../sql/views.sql)、[`../sql/functions.sql`](../sql/functions.sql)、[`../sql/procedures.sql`](../sql/procedures.sql)、[`../sql/triggers.sql`](../sql/triggers.sql)；安全初始化入口是 [`../sql/init.sql`](../sql/init.sql)，仅限本地课程库的销毁重建入口是 [`../sql/reset.sql`](../sql/reset.sql)。本页用于快速查阅字段含义和对象职责。

## 表

### 组织与账号

| 表 | 字段 | 说明 |
| --- | --- | --- |
| `dept` | `dept_id` PK, `dept_name` UNIQUE, `remark` | 部门 |
| `role` | `role_id` PK, `role_name` UNIQUE, `permission` | 角色与权限描述 |
| `user` | `user_id` PK, `user_name`, `login_name` UNIQUE, `password`, `id_card`, `phone`, `gender`, `dept_id` FK, `role_id` FK, `create_time` | 读者资料；`gender` 只能是“男/女”或 NULL；证件号、手机号可空且示例中为 NULL |

### 馆藏

| 表 | 字段 | 说明 |
| --- | --- | --- |
| `book_classify` | `classify_id` PK, `classify_name` UNIQUE, `parent_id` FK 可空, `remark` | 图书分类；`parent_id IS NULL` 表示顶级分类，非空必须是已存在的 `classify_id`（自引用外键 `fk_classify_parent`，`ON DELETE RESTRICT`） |
| `book` | `book_id` PK, `book_name`, `author`, `price`, `has_cd`, `publisher`, `classify_id` FK, `total`, `stock`, `isbn` UNIQUE, `create_time`, `remark` | `has_cd` 只能 0/1；`price ≥ 0`；`0 ≤ stock ≤ total`；`classify_id` 必须存在 |
| `price_log` | `log_id` PK, `book_id` FK, `old_price`, `new_price`, `change_time` | 定价变化审计；正常新增图书不记日志，`UPDATE price` 才记录；`book_id` 外键 `fk_price_log_book`，被审计图书不能直接删除 |

### 流通

| 表 | 字段 | 说明 |
| --- | --- | --- |
| `book_borrow` | `borrow_id` PK, `user_id` FK, `book_id` FK, `borrow_date`, `due_date`, `borrow_status`, `remark` | `due_date ≥ borrow_date`；状态 `0=未归还`、`1=已归还`、`2=已遗失`；新增时库存减 1 |
| `book_return` | `return_id` PK, `borrow_id` FK UNIQUE, `return_date`, `operator`, `remark` | 一条借阅至多一条归还记录；写入前验证借阅为未归还且日期合法，写入后库存 +1、状态改为已归还 |
| `book_lose` | `lose_id` PK, `borrow_id` FK UNIQUE, `lose_date`, `compensate`, `remark` | 一条借阅至多一条遗失记录；`compensate ≥ 0`；写入前验证借阅状态与日期，写入后状态改为已遗失，库存不再变化 |
| `book_appoint` | `appoint_id` PK, `user_id` FK, `book_id` FK, `appoint_time`, `appoint_status` | 预约；状态 `0=预约中`、`1=已完成`、`2=已取消`（SQL 层只保证取值合法，具体流转由业务层约定） |

`user` 的 `password` 列示例值是 BCrypt 格式哈希；没有登录存储过程、会话或认证中间件。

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

被引用的父记录不能删除（errno 1451）；向子表插入/更新不存在的父键失败（errno 1452）。父分类有子分类时删除父节点被拒，先删所有子分类才可删父节点。`user.dept_id` 可空，删除部门时只阻止仍被用户引用的情况。

说明：MySQL 把 `RESTRICT` 与 `NO ACTION` 视为等价，`information_schema.REFERENTIAL_CONSTRAINTS` 在部分版本可能把显式 `RESTRICT` 报告成 `NO ACTION`；两者行为相同，都是拒绝删除被引用父行。源码 `sql/tables.sql` 中 11 条外键均显式写了 `ON DELETE RESTRICT`。

## 显式 CHECK（8 个）

| 约束 | 规则 |
| --- | --- |
| `chk_user_gender` | `gender IN ('男','女') OR gender IS NULL` |
| `chk_book_price` | `price >= 0` |
| `chk_book_stock` | `stock >= 0 AND stock <= total` |
| `chk_book_cd` | `has_cd IN (0,1)` |
| `chk_borrow_status` | `borrow_status IN (0,1,2)` |
| `chk_borrow_dates` | `due_date >= borrow_date` |
| `chk_appoint_status` | `appoint_status IN (0,1,2)` |
| `chk_lose_compensate` | `compensate >= 0` |

`book_return.borrow_id` 与 `book_lose.borrow_id` 的唯一约束在数据库层阻止同一借阅登记两条同类记录。

## 连接关系

- 用户属于一个部门、拥有一个角色；部门或角色被引用时不能删除。
- 图书属于一个分类；被借阅、预约或价格日志引用的图书不能直接删除。
- 借阅是用户与图书之间的联系，借阅日期、应还日期和状态都记录在借阅单上。
- 归还与遗失都是借阅的可选一对一子记录；`book_borrow.borrow_status` 是当前状态的汇总，两个 AFTER INSERT 触发器负责保持同步。
- 价格日志从属于图书。

## 库存口径与防绕过

`book.stock = book.total − 该图书 borrow_status IN (0, 2) 的借阅行数`：未归还和已遗失都占用馆藏，已归还释放库存。

正常路径：

- 新增借阅：`trg_before_borrow_check` 校验库存 > 0，`trg_auto_borrow` 扣减库存 1。
- 归还：写入 `book_return`（写入前校验未归还、日期不早于借阅日），`trg_auto_return` 库存 +1 并把状态 `0→1`。
- 遗失：写入 `book_lose`（同样先校验），`trg_auto_lose` 只把状态 `0→2`，不动库存。

防绕过守卫：

- `trg_borrow_status_guard`（BEFORE UPDATE `book_borrow`）：**任何**直接状态更新都被拒绝，唯一放行的是“`OLD.borrow_status=0` → `NEW.borrow_status=1` 且该 `borrow_id` 已存在 `book_return` 行”或“`0` → `2` 且已存在 `book_lose` 行”——这只会发生在归还/遗失 AFTER INSERT 触发器内部。错误信息：`借阅状态只能通过归还或遗失登记变更，禁止直接修改`（SQLSTATE 45000 / errno 1644）。同时禁止修改借阅行的 `user_id` / `book_id`（错误信息：`借阅记录的图书与借阅人不允许修改`）。
- `trg_borrow_delete_guard`（BEFORE DELETE `book_borrow`）：无条件拒绝删除任何借阅记录（错误信息：`借阅记录不允许删除；请通过归还或遗失登记变更状态`）。
- 以上守卫只保护借阅状态和借阅行；`book.stock` / `book.total` 仍是可写的管理字段，直接调整库存没有额外触发器拦截，`CHECK` 只约束 `0 ≤ stock ≤ total`。

## 视图

| 视图 | 输出与用途 |
| --- | --- |
| `v_user_safe_info` | 用户、部门、角色、创建时间；不含密码与证件号 |
| `user_info_view` | `user_id,user_name,login_name,dept_name,role_name` |
| `user_book_borrow_view` | 用户、图书、出版社、借出日、归还日（LEFT JOIN，保留未归还记录） |
| `user_book_return_view` | 只展示已产生归还记录的用户与图书 |
| `v_borrow_info` | 借阅号、用户、图书、日期、可读状态文本 |
| `v_overdue_records` | 未归还且当前日期超过到期日的记录与逾期天数 |
| `v_user_borrow_stats` | 每位用户的总借阅次数，含次数为 0 的读者 |
| `v_book_hot` | 每本图书的借阅次数，含从未借出的图书 |
| `v_top_reader` | 借阅次数前三；次数相同按 `user_id` 升序 |
| `v_classify_assets` | 分类图书种类、库存册数、金额合计 |
| `v_demo_temp` | 轻量演示视图，便于练习 `ALTER VIEW` / `DROP VIEW` |

## 函数

| 函数 | 返回 | 规则 |
| --- | --- | --- |
| `f_calc_fine(p_borrow_date, p_return_date)` | `DECIMAL(10,2)` | 应还日期按借出日 + 30 天；逾期 1–10 天 0.5 元/天，11–30 天部分 1 元/天，>30 天部分 2 元/天；`return_date=NULL` 用 `CURDATE()` |
| `f_calc_deposit(p_book_id)` | `DECIMAL(10,2)` | 定价 × 1.5；不存在返回 0.00 |
| `f_get_borrow_count(p_user_id)` | `INT` | 该用户全部借阅记录数 |
| `f_is_overdue(p_borrow_id)` | `INT` | 未归还且当前日期大于应还日返回逾期天数，否则 0 |

滞纳金示例：逾期 0/1/10/11/30/31 天分别为 0、0.50、5、6、25、27 元（测试覆盖这组边界）。

## 存储过程

| 过程 | 说明 |
| --- | --- |
| `p_borrow_transaction(IN p_user_id, IN p_book_id, OUT p_msg)` | 借书步骤，**不含任何事务控制语句**：对图书行 `SELECT ... FOR UPDATE`，校验存在性与库存，写入借阅单（触发器扣库存）；失败消息写入 `p_msg`（“借阅失败：…”）；成功消息以“借阅成功”开头 |
| `p_generate_report()` | 游标遍历分类，输出各类种类数、库存与资产金额的报表行 |
| `p_top_reader_report()` | 游标输出借阅次数前三名 |
| `p_overdue_users()` | 游标遍历未还记录，用 `f_calc_fine(borrow_date,NULL)` 只输出当前产生正滞纳金的记录 |
| `p_book_lose_report()` | 游标输出遗失赔偿报表 |

报表过程通过多个 `SELECT` 结果集返回文本行，适合命令行演示；没有建临时报表表。

### 调用方掌控事务

`p_borrow_transaction` 内部没有 `START TRANSACTION` / `COMMIT` / `ROLLBACK`，不会提交或回滚调用方已有的事务。事务边界由调用方负责：

```sql
START TRANSACTION;
CALL p_borrow_transaction(1, 1, @msg);
SELECT @msg;
-- @msg 以“借阅成功”开头就 COMMIT，否则 ROLLBACK
COMMIT;   -- 或 ROLLBACK;
```

过程内的 `CONTINUE HANDLER FOR SQLEXCEPTION` 只记录 `MESSAGE_TEXT` 并把消息写入 `p_msg`；失败语句本身由数据库回滚，但调用方仍需根据失败消息执行 `ROLLBACK` 以撤销本事务中更早的修改并释放行锁。完整 Python 示例见 [`../examples/borrow_transaction_demo.py`](../examples/borrow_transaction_demo.py)。并发抢最后一本时，`FOR UPDATE` 让两个连接串行进入校验，只有一个能成功借出。注意在 `autocommit=1` 的连接里直接单条 `CALL` 会让成功语句立即提交，调用方应在自己的事务里调用。

## 触发器（9 个）

| 触发器 | 时机 / 表 | 行为 |
| --- | --- | --- |
| `trg_before_borrow_check` | BEFORE INSERT `book_borrow` | 库存为 0 拒绝借阅（SIGNAL 45000） |
| `trg_auto_borrow` | AFTER INSERT `book_borrow` | 目标图书库存 −1 |
| `trg_borrow_status_guard` | BEFORE UPDATE `book_borrow` | 拒绝直接改状态；只放行归还/遗失登记触发的 `0→1` / `0→2`；拒绝改 `user_id` / `book_id` |
| `trg_borrow_delete_guard` | BEFORE DELETE `book_borrow` | 拒绝删除任何借阅记录 |
| `trg_before_return_check` | BEFORE INSERT `book_return` | 借阅必须存在、当前为未归还、归还日不早于借出日 |
| `trg_auto_return` | AFTER INSERT `book_return` | 对应图书库存 +1、借阅状态改为已归还（0→1） |
| `trg_before_lose_check` | BEFORE INSERT `book_lose` | 借阅必须存在、当前为未归还、遗失日不早于借出日 |
| `trg_auto_lose` | AFTER INSERT `book_lose` | 借阅状态改为已遗失（0→2），不恢复库存 |
| `trg_update_price_log` | AFTER UPDATE `book` | `price` 实际变化时记录旧值、新值、时间 |

## 初始化脚本与载入顺序

| 脚本 | 语义 |
| --- | --- |
| `sql/init.sql` | `CREATE DATABASE IF NOT EXISTS books`；`CREATE TABLE IF NOT EXISTS`（不改已有表结构）；示例数据仅在 `dept` 表为空时写入；`CREATE OR REPLACE VIEW` / `DROP ... IF EXISTS` 后重建函数、过程、触发器；不执行 `DROP DATABASE` / `DROP TABLE` / `TRUNCATE` / `DELETE` |
| `sql/reset.sql` | **仅限本地课程环境，执行前确认库名**：第一条可执行语句是 `DROP DATABASE IF EXISTS books`，随后重建 `books` 并写入示例数据 |

两个入口都按 `tables.sql → seed.sql → views.sql → functions.sql → procedures.sql → triggers.sql → check.sql` 的顺序 `SOURCE`，必须在仓库根目录执行。`seed.sql` 在 `triggers.sql` 之前，因为示例历史记录按最终状态直接写入，触发器创建后再写会被当作新的借出/归还。重复执行 `init.sql` 不会删除已有数据，也不会重复插入示例数据；它只替换同名视图、函数、存储过程和触发器。

`init.sql` 不迁移旧表结构：旧版 `books.sql` 创建的本地 `books` 库如需补齐 `book_classify.parent_id` 自引用外键、`price_log.book_id` 外键及显式 `ON DELETE RESTRICT`，应使用 `reset.sql` 重建（会丢数据）或手写 `ALTER TABLE` 迁移。

视图、过程和函数的 `DEFINER` 会记录执行脚本的当前账号；换到另一个实例，请用目标实例有权限的账号重新执行脚本，不要直接把带旧 DEFINER 的 dump 导入。

## 兼容性

- 目标：MySQL 8.0 与 MariaDB 10.11，InnoDB，`utf8mb4`。本机已在 MariaDB 10.11.10 实测 56 项集成测试通过；MySQL 8.0 由 `.github/workflows/database.yml` 的 `mysql:8.0` 服务容器运行，结果以 Actions 记录为准。
- 客户端命令依赖 `SOURCE`、`DELIMITER`，测试通过 `MYSQL_BIN` 跨平台调用 `mysql` / `mariadb` 客户端；PyMySQL 在 MySQL 8 的 `caching_sha2_password` 下需要 `cryptography`（见 `requirements-dev.txt`）。
