# 数据库对象速查

数据库名 `books`，存储引擎 InnoDB，字符集 `utf8mb4`。完整可执行定义以 [`../sql/books.sql`](../sql/books.sql) 为准，本页用于快速查阅字段含义和对象职责。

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
| `book_classify` | `classify_id` PK, `classify_name` UNIQUE, `parent_id`, `remark` | 图书分类；`parent_id=0` 表示顶级，可扩展子分类 |
| `book` | `book_id` PK, `book_name`, `author`, `price`, `has_cd`, `publisher`, `classify_id` FK, `total`, `stock`, `isbn` UNIQUE, `create_time`, `remark` | `has_cd` 只能 0/1；`price≥0`；`0≤stock≤total`；`classify_id` 必须存在 |
| `price_log` | `log_id` PK, `book_id` FK, `old_price`, `new_price`, `change_time` | 定价变化审计；正常新增图书不记日志，`UPDATE price` 才记录 |

### 流通

| 表 | 字段 | 说明 |
| --- | --- | --- |
| `book_borrow` | `borrow_id` PK, `user_id` FK, `book_id` FK, `borrow_date`, `due_date`, `borrow_status`, `remark` | `due_date≥borrow_date`；状态 `0=未归还`、`1=已归还`、`2=已遗失` |
| `book_return` | `return_id` PK, `borrow_id` FK UNIQUE, `return_date`, `operator`, `remark` | 一条借阅至多一条归还记录；写入前验证借阅为未归还且日期合法，写入后库存 +1、状态改为已归还 |
| `book_lose` | `lose_id` PK, `borrow_id` FK UNIQUE, `lose_date`, `compensate`, `remark` | 一条借阅至多一条遗失记录；`compensate≥0`；写入前验证借阅状态与日期，写入后状态改为已遗失，库存不再变化 |
| `book_appoint` | `appoint_id` PK, `user_id` FK, `book_id` FK, `appoint_time`, `appoint_status` | 预约；状态 `0=预约中`、`1=已完成`、`2=已取消`（示例中为 0–2 的状态约束，具体含义由业务层约定；SQL 层只保证取值合法） |

`user` 的 `password` 列示例值是 BCrypt 格式哈希；没有登录存储过程、会话或认证中间件。

## 显式 CHECK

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

另有 9 条外键；`book_return.borrow_id` 与 `book_lose.borrow_id` 的唯一约束在数据库层阻止同一借阅登记两条同类记录。

## 连接关系

- 用户属于一个部门、拥有一个角色；部门或角色被引用时不能删除。
- 图书属于一个分类；被借阅记录引用的图书不能直接删除。
- 借阅是用户与图书之间的联系，借阅日期、应还日期和状态都记录在借阅单上。
- 归还与遗失都是借阅的可选一对一子记录；`book_borrow.borrow_status` 是当前状态的汇总，两个触发器负责保持同步。
- 价格日志从属于图书。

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
| `v_demo_temp` | 轻量演示视图，便于练习 `ALTER VIEW`/`DROP VIEW` |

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
| `p_borrow_transaction(IN user_id, IN book_id, OUT msg)` | 在事务中对图书行加写锁，校验存在性与库存，写入借阅单并提交；校验失败或 SQL 异常回滚，`msg` 返回原因；并发抢最后一本时只有一个成功 |
| `p_generate_report()` | 游标遍历分类，输出各类种类数、库存与资产金额的报表行 |
| `p_top_reader_report()` | 游标输出借阅次数前三名 |
| `p_overdue_users()` | 游标遍历未还记录，用 `f_calc_fine(borrow_date,NULL)` 只输出当前产生正滞纳金的记录 |
| `p_book_lose_report()` | 游标输出遗失赔偿报表 |

报表过程通过多个 `SELECT` 结果集返回文本行，适合命令行演示；没有建临时报表表。

## 触发器

| 触发器 | 时机 / 表 | 行为 |
| --- | --- | --- |
| `trg_before_borrow_check` | BEFORE INSERT `book_borrow` | 库存为 0 拒绝借阅（SIGNAL 45000） |
| `trg_auto_borrow` | AFTER INSERT `book_borrow` | 目标图书库存 −1 |
| `trg_before_return_check` | BEFORE INSERT `book_return` | 借阅必须存在、当前为未归还、归还日不早于借出日 |
| `trg_auto_return` | AFTER INSERT `book_return` | 借阅状态改为已归还、对应图书库存 +1 |
| `trg_before_lose_check` | BEFORE INSERT `book_lose` | 借阅必须存在、当前为未归还、遗失日不早于借出日 |
| `trg_auto_lose` | AFTER INSERT `book_lose` | 借阅状态改为已遗失（不再恢复库存） |
| `trg_update_price_log` | AFTER UPDATE `book` | `price` 实际变化时记录旧值、新值、时间 |

## 初始化脚本的副作用

脚本先 `DROP DATABASE IF EXISTS books`，再依次建表、插入示例数据、创建视图/函数/存储过程/触发器，最后输出对象和行数自检结果。不能对需要保留数据的库运行。

视图、过程和函数的 `DEFINER` 会记录执行脚本的当前账号；如果换到另一个实例，请用目标实例有权限的账号重新执行脚本，不要直接把带旧 DEFINER 的 dump 导入。
