# 更新记录

## 2026-12-31

本次为课程数据库项目的安全与一致性整改，SQL 行为有变化，详见下面“语义与升级注意”。

### 变更

- **拆分 SQL 入口（P0-05）**：删除 `sql/books.sql`，拆为 `sql/init.sql`（`CREATE DATABASE IF NOT EXISTS`、`CREATE TABLE IF NOT EXISTS`，不执行删库/删表/清空；重复执行保留已有表数据，只重建视图、函数、存储过程、触发器）和 `sql/reset.sql`（顶部显著标注“仅限本地课程环境，执行前确认库名”，第一条可执行语句是 `DROP DATABASE IF EXISTS books`）。其余 SQL 拆为 `tables.sql`、`seed.sql`、`views.sql`、`functions.sql`、`procedures.sql`、`triggers.sql`、`check.sql`；载入顺序为 tables → seed → views → functions → procedures → triggers → check。
- **示例数据幂等**：`seed.sql` 仅在 `dept` 表为空时写入示例行，重复执行或对已有数据的库执行不会覆盖、不会重复插入。
- **库存防绕过（P0-05）**：新增 `trg_borrow_status_guard`（BEFORE UPDATE `book_borrow`）与 `trg_borrow_delete_guard`（BEFORE DELETE `book_borrow`）。直接 `UPDATE borrow_status`（含 0→1、0→2、1→0、3→0、3→1）及直接修改借阅人/图书被 `SIGNAL SQLSTATE '45000'` 拒绝；直接 `DELETE` 借阅行被无条件拒绝。正常借出、归还、遗失路径不受阻，库存不双补。触发器总数 7 → 9。
- **外键（P0-05）**：`book_classify.parent_id` 改为可空并新增自引用外键 `fk_classify_parent`（`ON DELETE RESTRICT`），顶级分类用 `NULL` 表示；`price_log.book_id` 新增外键 `fk_price_log_book`；其余外键统一显式 `ON DELETE RESTRICT`。外键总数 9 → 11。被引用父记录不能删除，父分类有子分类时删除被拒，不存在的父键插入/更新失败。
- **事务归属（P0-05）**：`p_borrow_transaction` 移除内部 `START TRANSACTION` / `COMMIT` / `ROLLBACK`，只保留 `SELECT ... FOR UPDATE`、校验、插入借阅与 `CONTINUE HANDLER` 消息处理。调用方必须自己开启事务、读取 `@msg`、按“借阅成功”前缀决定 `COMMIT` 或 `ROLLBACK`。测试与示例脚本 `examples/borrow_transaction_demo.py` 均已改为调用方掌控事务。
- **测试**：`tests/test_database.py` 从 40 项扩到 56 项。更新了因重构而变化的结构期望（触发器 9、外键 11、顶级分类 `parent_id IS NULL`、并发测试先写合法归还记录以配合状态守卫），新增初始化安全/幂等、外键行为、库存防绕过、调用方事务控制回归测试；外键元数据断言改为 `information_schema.REFERENTIAL_CONSTRAINTS` 加源码显式 `ON DELETE RESTRICT` 检查（兼容 MySQL 将 RESTRICT/NO ACTION 视为等价），视图 Top3 测试固定并列排序。
- **CI（P0-01）**：新增 `.github/workflows/database.yml`，在 `push` / `pull_request`（`main`）与 `workflow_dispatch` 时启动 `mysql:8.0` 服务容器（`mysqladmin ping` 健康检查），安装 Python 3.12、`requirements-dev.txt` 和 MySQL 客户端，注入一次性 CI 测试口令 `MYSQL_PWD`，执行 `sql/init.sql` 后运行 `python -m unittest discover -s tests -v`。README 顶部加入真实 Actions badge；本机未运行过 MySQL 8.0，首次 CI 结果以 Actions 记录为准。
- **依赖（P2-16）**：`requirements-dev.txt` 保留 `PyMySQL==1.1.2`，新增 `cryptography==51.0.1`（MySQL 8 默认 `caching_sha2_password` 需要）；新增 `.github/dependabot.yml`（pip 根目录 + GitHub Actions，每周检查）。
- **文档与格式（P2-17）**：重写 `README.md` 与 `docs/schema.md`，新增 `.editorconfig` 与 `examples/borrow_transaction_demo.py`。未改变 SQL 文件的缩进格式。

### 验证记录

- 本地 Windows，MariaDB 10.11.10（端口 3317），Python 3.14.6，按 `requirements-dev.txt` 新安装的 PyMySQL 1.1.2 + cryptography 51.0.1，2026-12-31 19:43：`Ran 56 tests in 50.578s`，`OK`（56/56）。此前同一套测试也以工作区既有依赖跑通过（`Ran 56 tests in 51.179s`，`OK`）。
- 调用方事务示例脚本在本地 MariaDB 实测：成功路径输出 `p_msg: 借阅成功（book_id=1，剩余库存=997）`、`调用方决定: COMMIT`、库存 `998 -> 997`；不存在的图书输出 `借阅失败：图书不存在（book_id=999999）`、`调用方决定: ROLLBACK`，库存不变。
- 工作流文件用 actionlint 1.7.12（启用 shellcheck、pyflakes）静态检查：0 个错误。这只是 YAML/表达式/内嵌 shell 的静态检查，不等于 GitHub Actions 已运行。
- 首轮运行同一套 56 项时有 12 个失败：11 个是 MariaDB `SHOW CREATE TABLE` 省略默认等价 `ON DELETE RESTRICT` 的元数据断言，1 个是 `v_top_reader` 并列排序不稳定；已按上面“测试”所述修正后复跑通过。这是真实本机结果，不是对 MySQL 8.0 的实测。

### 语义与升级注意

- 旧 `sql/books.sql` 已移除，其中的 `DROP DATABASE` 不再位于默认初始化路径；只想安全初始化请用 `sql/init.sql`，`sql/reset.sql` 仅限本地课程/专用测试实例。
- `init.sql` 不会修改已存在的旧表结构，不是迁移工具。旧版本地 `books` 库需要 `reset.sql` 重建（会丢数据）或手写 `ALTER TABLE` 迁移，才能获得 `parent_id` 可空自引用外键、`price_log` 外键及全部显式 `ON DELETE RESTRICT`。
- `book_classify.parent_id` 的顶级值从 `0` 变为 `NULL`；读取分类层级的查询/示例若假设 `0` 需要同步调整。
- 直接修改 `book_borrow.borrow_status`、`user_id`、`book_id` 或直接删除借阅记录现在会失败（SQLSTATE 45000 / errno 1644）；归还/遗失必须通过插入 `book_return` / `book_lose` 完成。
- 在 `autocommit=1` 的连接里单条 `CALL p_borrow_transaction(...)` 不再等于一个受保护事务：过程不提交/回滚，成功语句由自动提交立即生效；调用方应在自己的 `START TRANSACTION` 内调用并按 `@msg` 决定提交或回滚。
- 库存防绕过只覆盖借阅状态与借阅行；`book.stock` / `book.total` 仍可直接更新，未新增库存调整触发器。
- MySQL 8.0 工作流已配置但本机没有 Docker daemon，未在本地实测；不把 CI 预先标记为通过。
