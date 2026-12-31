# 图书管理系统 · MySQL 数据库设计

[![Database CI](https://github.com/Z3126/mysql-library-management/actions/workflows/database.yml/badge.svg?branch=main)](https://github.com/Z3126/mysql-library-management/actions/workflows/database.yml)

一个纯 SQL 的图书借阅数据库：覆盖藏书、借阅、归还、遗失赔偿、软归档与价格审计，可在 MySQL 8.0 / MariaDB 10.11 上从空库初始化并运行真实集成测试。项目重点是 InnoDB 关系建模、约束、触发器、存储程序、最小权限账号与由调用方掌控的事务；不包含后端接口、登录或前端页面。

## 目录

```text
mysql-library-management/
├─ sql/
│  ├─ init.sql                 # 安全说明页：只输出提示，本身不改数据库
│  ├─ reset.sql                # 安全说明页：只输出提示，本身不删库
│  ├─ tables.sql               # 10 张表、11 条外键、9 个显式 CHECK、生成列部分唯一索引
│  ├─ seed.sql                 # 仅在 dept 为空时写入示例数据
│  ├─ views.sql                # 10 个 SQL SECURITY INVOKER 视图
│  ├─ functions.sql            # 4 个 INVOKER 函数
│  ├─ procedures.sql           # 借书、软归档与 4 个报表过程，共 6 个 INVOKER 过程
│  ├─ triggers.sql             # 9 个触发器：库存联动、状态守卫、30 天借期、遗失减馆藏、审计
│  ├─ check.sql                # 对象计数与各表行数自检
│  └─ migrations/
│     └─ 20261231_audit_hardening.sql  # 旧结构库保留数据的升级脚本
├─ tools/
│  ├─ db_runner.py             # 可移植入口：init / reset --reset-local-books（经标准输入，无 SOURCE）
│  └─ install_app_user.py      # 创建/重置最小权限应用账号并授予 EXECUTE
├─ tests/
│  ├─ test_database.py         # 既有集成测试（unittest）
│  └─ test_audit_regressions.py# 本次整改的数据库回归（unittest）
├─ examples/borrow_transaction_demo.py
├─ docs/schema.md              # 字段、约束、视图、过程、权限与迁移速查
├─ .github/workflows/database.yml
├─ .github/dependabot.yml
├─ requirements-dev.txt
├─ CHANGELOG.md
├─ .editorconfig
├─ LICENSE
└─ README.md
```

## 快速开始

需要本机运行中的 MySQL 8.0 或 MariaDB 10.11，以及 `mysql` / `mariadb` 命令行客户端。Python 3.8+。所有命令可在任意工作目录执行，强烈建议在仓库根目录执行。

### 初始化与重置

```bash
python -m pip install -r requirements-dev.txt
python tools/db_runner.py init
```

`db_runner.py init` 把 `sql/` 下脚本按 `tables → seed → views → functions → procedures → triggers → check` 的顺序拼接，经标准输入交给客户端；开头显式设置 sql_mode。`sql/init.sql` 只是说明页，直接 `mysql < sql/init.sql` 只会打印提示，不会建库。

- `init`：`CREATE DATABASE IF NOT EXISTS` + `CREATE TABLE IF NOT EXISTS`；没有 `DROP DATABASE` / `DROP TABLE` / `TRUNCATE` / `DELETE`。示例数据只在 `dept` 为空时写入；视图/函数/过程/触发器按当前定义重建。已有表结构不会被修改。
- 只想销毁并重建本机课程/测试库时：

```bash
python tools/db_runner.py reset --reset-local-books
```

`reset` 必须显式带 `--reset-local-books`，且目标主机只能是回环地址（`127.0.0.1` / `localhost` / `::1`）；否则在连接数据库前就以非零退出码拒绝。`sql/reset.sql` 本身只含说明和一条提示 `SELECT`，误喂给客户端不会删库。**重置与测试都会删除整个 `books` 库，不要指向存有需要保留数据的实例。**

Windows 下设置客户端路径示例：

```powershell
$env:MYSQL_HOST = "127.0.0.1"
$env:MYSQL_PORT = "3310"
$env:MYSQL_USER = "root"
$env:MYSQL_PWD = ""          # 有口令时填本机口令；不要把真实口令提交到仓库
$env:MYSQL_BIN = "C:\path\to\mariadb-10.11.10-winx64\bin\mariadb.exe"
python tools/db_runner.py init
```

客户端选择顺序：`--client` > 环境变量 `MYSQL_BIN` > PATH 中的 `mysql` / `mariadb`。`mysql` 与 `mariadb` 客户端均可。

### 最小权限应用账号

```bash
# 先保证例程已创建：python tools/db_runner.py init
export APP_DB_PASSWORD='choose-a-long-local-password'     # 或 PowerShell: $env:APP_DB_PASSWORD = '...'
python tools/install_app_user.py --app-user library_app --app-host %
```

脚本可重复执行：先 `CREATE USER IF NOT EXISTS` / `ALTER USER` / `REVOKE ALL PRIVILEGES, GRANT OPTION`，然后只授予：

- `books.*` 的 `SELECT, INSERT, UPDATE, DELETE`（INVOKER 视图以调用者身份读基表，必须有表级 SELECT）；
- `books` 库内每个现有函数和存储过程的 `EXECUTE`（INVOKER 过程/函数以调用者身份执行，过程内部调用函数也需要函数 EXECUTE）；
- 不授予 `CREATE / ALTER / DROP / INDEX / REFERENCES / TRIGGER / CREATE ROUTINE / ALTER ROUTINE / CREATE USER / FILE / SUPER / GRANT OPTION`。

口令必须通过环境变量 `APP_DB_PASSWORD` 或 `--app-password` 提供，至少 8 个字符。`--show-only` 只打印将执行的 SQL。回归测试用该账号真实完成：读取全部视图、读取表、在事务里调用 `p_borrow_transaction`、调用函数、还书、登记遗失、改价触发审计、取消预约（更新预约状态），并确认 DDL 被拒绝。

### 运行集成测试

```bash
python -m unittest discover -s tests -v
```

每个写操作用例都通过 `tools/db_runner.py reset --reset-local-books` 从干净基线开始（会重建 `books` 库）。连接参数环境变量：`MYSQL_HOST`（默认 127.0.0.1）、`MYSQL_PORT`（默认 3306）、`MYSQL_USER`（默认 root）、`MYSQL_PWD`（默认空）、`MYSQL_BIN`（默认 `mysql`）。`MYSQL_PWD` 通过子进程环境传递，不写进命令行。PyMySQL 连接 MySQL 8 默认 `caching_sha2_password` 需要 `cryptography`（见 `requirements-dev.txt`）。

测试代码不使用 `SOURCE`，不依赖 Windows 专属命令；入口脚本由 `sys.executable` 调用 `db_runner.py`，其余 SQL 文件直接喂给 `MYSQL_BIN`。

### 调用方掌控事务的借书示例

```sql
START TRANSACTION;
CALL p_borrow_transaction(1, 1, @msg);
SELECT @msg;
-- 以“借阅成功”开头就 COMMIT，否则 ROLLBACK
COMMIT;
```

```bash
python examples/borrow_transaction_demo.py 1 1
```

`p_borrow_transaction` 内部没有任何事务控制语句，只做 `SELECT ... FOR UPDATE`、校验、插入借阅与消息捕获；成功语句在 `autocommit=1` 下会立刻生效，因此调用方应先 `START TRANSACTION`，再按 `@msg` 决定 `COMMIT` / `ROLLBACK`。

### 从旧结构库升级（保留数据）

`init` 不修改已存在的表结构。旧版 `books` 库请按顺序执行：

```bash
# 1) 在 books 库上执行迁移脚本（会先移除旧的视图/过程/函数/触发器，再改表并修复数据）
mysql --default-character-set=utf8mb4 books < sql/migrations/20261231_audit_hardening.sql
# 2) 重新载入当前视图、函数、过程、触发器（seed 因 dept 非空自动跳过）
python tools/db_runner.py init
```

迁移脚本做的事：移除角色表上的装饰性权限列；移除用户表的口令哈希、证件号、手机号列；给图书表添加 `is_archived` 及 CHECK；给借阅表添加生成列 `active_key` 与唯一索引 `uk_borrow_active`；把历史应还日期统一为借出日 + 30 天；对历史已遗失记录逐本把 `book.total` 减 1（等价于新遗失触发器在旧数据上的补账）。若存在同一用户同一本书多条未还/遗失记录，或某书 `total` 小于其遗失记录数，迁移在改数据前以 SIGNAL 中止，需人工处理后再跑。**迁移前请备份。** 旧库只是测试数据时，也可直接用 `reset --reset-local-books` 重建专用测试库。

## 数据库对象（最终结构）

| 类型 | 数量 | 说明 |
| --- | ---: | --- |
| 基础表 | 10 | `dept`、`role`、`user`、`book_classify`、`book`、`book_borrow`、`book_return`、`book_appoint`、`book_lose`、`price_log` |
| 外键 | 11 | 全部显式 `ON DELETE RESTRICT`，分类含自引用父子外键，价格日志指向图书 |
| 显式 CHECK | 9 | 性别、价格非负、库存范围、光盘标记、归档标记、借阅状态与日期、预约状态、赔偿非负 |
| 视图 | 10 | 全部 `SQL SECURITY INVOKER`；不含演示视图 |
| 函数 | 4 | 全部 `SQL SECURITY INVOKER` |
| 存储过程 | 6 | 5 个 INVOKER 业务/报表过程 + `p_borrow_transaction`，全部 INVOKER；不收事务控制 |
| 触发器 | 9 | 全部由安装账号定义并显式 `SQL SECURITY INVOKER` |
| 唯一约束/索引 | 多 | 含 `uk_borrow_active (user_id, book_id, active_key)` 的部分唯一语义 |

### 表

- `dept(dept_id, dept_name, remark)`
- `role(role_id, role_name)` — 不含任何装饰性权限字符串
- `user(user_id, user_name, login_name, gender, dept_id, role_id, create_time)` — 不保存口令哈希与个人敏感信息
- `book_classify(classify_id, classify_name, parent_id, remark)` — `parent_id IS NULL` 为顶级
- `book(book_id, book_name, author, price, has_cd, publisher, classify_id, total, stock, isbn, is_archived, create_time, remark)`
- `price_log(log_id, book_id, old_price, new_price, change_time)`
- `book_borrow(borrow_id, user_id, book_id, borrow_date, due_date, borrow_status, remark, active_key)` — `borrow_status` 0 未还 / 1 已还 / 2 遗失；`active_key` 为 STORED 生成列 `IF(borrow_status IN (0,2), 1, NULL)`，已还为 NULL 不参与唯一冲突
- `book_return(return_id, borrow_id, return_date, operator, remark)`
- `book_lose(lose_id, borrow_id, lose_date, compensate, remark)`
- `book_appoint(appoint_id, user_id, book_id, appoint_time, appoint_status)`

完整字段、CHECK 名称、视图列与过程输出见 [`docs/schema.md`](docs/schema.md)。

## 业务规则

### 库存与借阅状态机

- 库存口径：`stock = total − 该图书 borrow_status = 0（未还）的借阅行数`。未还占用在架库存；归还释放库存；遗失时 `total` 减 1、`stock` 不变，遗失记录不再占用在架库存，也不计入馆藏总量。
- 新增借阅：`trg_before_borrow_check` 依次拒绝已归档图书、库存不足（< 1）、以及应还日期不等于借出日 + 30 天；随后 `trg_auto_borrow` 扣库存 1。存储过程 `p_borrow_transaction` 也先拒绝归档图书并锁定图书行。
- 归还：写 `book_return` 前校验借阅存在、未归还、日期不早于借出日；`trg_auto_return` 库存 +1 并把状态 `0→1`。
- 遗失：写 `book_lose` 前做同样校验；`trg_auto_lose` 先锁定图书行，`total` 为 NULL 或小于 1 时 SIGNAL 拒绝（不下溢），否则 `total−1`、状态 `0→2`，`stock` 不变。因此遗失后 `stock = total − 未还数` 仍守恒。
- 防绕过：`trg_borrow_status_guard` 拒绝对 `book_borrow` 的任何直接状态更新，只放行归还/遗失登记触发的 `0→1` / `0→2`，并禁止修改 `user_id` / `book_id`；`trg_borrow_delete_guard` 拒绝删除任何借阅历史。被拒语句不改变状态、库存与行数。`book.stock` / `book.total` 仍是可写管理字段，直接调整没有额外触发器拦截，CHECK 只约束 `0 ≤ stock ≤ total`。

### 同一用户同一本书

旧记录全部保留。唯一索引 `uk_borrow_active (user_id, book_id, active_key)` 保证同一用户同一本书最多一条未还或遗失记录；归还后 `active_key` 自动变为 NULL，可再次借阅同一本书，历史行不冲突。遗失仍占用名额，故不能重复借出同一本书。

### 借期 30 天

`trg_before_borrow_check` 对每一次 `INSERT book_borrow` 校验 `due_date = DATE_ADD(borrow_date, INTERVAL 30 DAY)`，不论直接 INSERT 还是过程调用；历史种子数据也全部规范为 30 天。`v_overdue_records` 与 `f_calc_fine` 只使用 `due_date`（函数为借出日 + 30 天）作为到期依据，不再出现第二个“+30 天”阈值。

### 预约表（实验性）

`book_appoint` 是**实验性**课程表，**不包含**预约状态机：没有预约相关触发器或存储过程，不会在借出时自动改预约，不提供归还通知、自动取消或过期规则，仅保留表结构和状态取值 CHECK（0/1/2）。README 不再声称预约流程已实现；需要真实预约流程时应作为独立功能设计与实现。

### 软归档（删除路径）

`CALL p_archive_book(book_id, @msg)` 提供显式软删除：图书不存在、已归档、或仍有未归还借阅时拒绝并写入原因；成功后 `is_archived=1`。归档不删除图书行、不删除借阅/归还/遗失历史、不破坏外键；`v_book_hot`、`v_classify_assets` 与 `p_generate_report` 排除归档图书，直接借阅与过程借阅均以“已归档”拒绝。`UPDATE book SET is_archived=0` 可恢复上架。该过程不做级联归档或强制停借校验以外的业务裁决。

### 报表与视图口径

- `v_classify_assets` 与 `p_generate_report` 只按直属分类统计在架图书（`k.classify_id = c.classify_id AND k.is_archived = 0`），父分类不再把子分类图书重复累加；所有分类金额之和等于 `SUM(price*stock)`（在架图书）。
- `v_top_reader` 用 `DENSE_RANK() OVER (ORDER BY borrow_count DESC)`，保留全部并列且名次密集：示例数据为第 1 名小影（5 次）、并列第 2 名小刚/大梅/admin（各 4 次），共 4 行；`p_top_reader_report` 同样输出 3 行“第2名”。`rank_no` 是确定列，不再用 `LIMIT` 或不确定排序。
- 逾期以 `due_date < CURDATE()` 判定且只取未归还记录；`f_calc_fine` 逾期天数按 `due_date`（借出+30 天）计算，分段累计 0.5/1/2 元。

### 事务与并发

`p_borrow_transaction(IN p_user_id, IN p_book_id, OUT p_msg)`：调用方开事务；过程对图书行 `FOR UPDATE`；不存在/已归档/库存不足时把原因写入 `p_msg` 并返回；否则插入借阅，由触发器校验并扣库存；`CONTINUE HANDLER FOR SQLEXCEPTION` 只捕获 `MESSAGE_TEXT` 并加“借阅失败：”前缀。失败时调用方需 `ROLLBACK`（同时释放行锁）。回归测试覆盖调用方 `ROLLBACK`、`COMMIT`、失败保留先前修改、外键异常回滚，以及两个连接并发抢最后一本仅一个成功。

## 视图（10 个，全部 SQL SECURITY INVOKER）

所有视图显式 `SQL SECURITY INVOKER`，`DEFINER` 由安装时的 `CURRENT_USER` 决定，无硬编码账号、无 SUPER 依赖。验收回归验证：用安装账号的替代账号完成安装后删除该账号，再以仅有 SELECT 权限的读者账号、默认库为空时跨库读取全部 10 个视图成功；应用账号同样可调用全部函数与 4 个报表过程，且这些例程在安装者账号删除后仍工作。

| 视图 | 用途 |
| --- | --- |
| `v_user_safe_info` | 用户、部门、角色、创建时间（表已无敏感凭据列，视图只输出业务列） |
| `user_info_view` | 用户、登录名、部门名、角色名 |
| `user_book_borrow_view` / `user_book_return_view` | 借阅/归还明细 |
| `v_borrow_info` | 借阅号、用户、图书、日期、可读状态 |
| `v_overdue_records` | 未归还且已过 `due_date` 的记录与逾期天数（按 `due_date` 判定） |
| `v_user_borrow_stats` / `v_book_hot` | 用户借阅次数（含 0）、在架图书热度（含 0，排除归档） |
| `v_top_reader` | 借阅次数前三名，密集排名、并列全保留 |
| `v_classify_assets` | 直属分类在架图书的种类、库存册数、金额 |

## 触发器（9 个）与存储程序

触发器：`trg_before_borrow_check`、`trg_auto_borrow`、`trg_borrow_status_guard`、`trg_borrow_delete_guard`、`trg_before_return_check`、`trg_auto_return`、`trg_before_lose_check`、`trg_auto_lose`、`trg_update_price_log`。函数：`f_calc_fine`、`f_calc_deposit`、`f_get_borrow_count`、`f_is_overdue`。过程：`p_borrow_transaction`、`p_archive_book`、`p_generate_report`、`p_top_reader_report`、`p_overdue_users`、`p_book_lose_report`。全部例程 `SQL SECURITY INVOKER`。

注意：MySQL/MariaDB 不允许 AFTER INSERT 触发器更新调用语句已经读取的表。`INSERT INTO book_lose(...) SELECT ... FROM book_borrow` 会触发错误 1442；应先查出 `borrow_id` 再用 `VALUES` 插入（测试与业务代码均如此）。

## 显式 SQL 模式

`db_runner.py`、测试连接、各 SQL 文件顶部统一设置：

```text
STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION
```

回归测试验证会话包含这些标志，并验证 `SELECT dept_id, user_name, COUNT(*) FROM user GROUP BY dept_id` 被 `ONLY_FULL_GROUP_BY` 拒绝。

## 测试覆盖与验证记录

共 72 项：`tests/test_database.py` 的既有 56 项套件加 `tests/test_audit_regressions.py` 的 16 项回归。回归覆盖：全部视图与例程 INVOKER 且无固定定义者依赖、最小权限账号真实读写与 DDL 拒绝、敏感列移除、同人同书部分唯一与归还重借、30 天借期、遗失减 `total` 且不下溢、预约实验性口径、软归档全链路、直属分类不重复计价、逾期按 `due_date`、Top3 密集排名、演示视图移除、可移植入口与 reset 护栏、显式 SQL 模式、文档与实现一致。

本机真实环境为 Windows、MariaDB 10.11.10、Python 3.14.6、PyMySQL 1.1.2。最终全量结果见 `CHANGELOG.md` 的本次记录；MySQL 8.0 由 GitHub Actions 工作流 `Database CI` 在 `mysql:8.0` 服务容器中运行 `python tools/db_runner.py init` 和同一套测试，结果以 Actions 运行记录为准。

## 已知范围与残余风险

- 本项目只面向 MySQL 8.0 / MariaDB 10.11；本机没有 Docker，MySQL 8.0 结果只由 CI 记录证明，不在本地宣称通过。
- 安全边界是数据库层：表级最小权限账号仍可执行被授予的 DML，能直接调整 `book.stock` / `book.total`（受 CHECK 约束）；没有行级安全、审计日志防篡改、备份恢复或列级加密方案。表已移除敏感凭据列，若业务需要保存此类数据，应放在独立身份/个人信息系统中做加密、脱敏与访问控制，而不是加回本练习库。
- 预约仅为实验性表，不提供完整状态机；不要据此对外承诺预约业务。
- 软归档是可逆标记，不阻止管理员显式更新 `is_archived`；未实现归档审批或级联停用预约。
- 触发器的 INVOKER 与表级授权相关；重新执行 `init` 会以当前执行脚本的账号重建程序对象，`DEFINER` 随安装账号变化，应使用受控安装账号并在迁移/升级后核对 `SHOW GRANTS`。
- `init` 不改旧表结构；旧库需按上述迁移步骤执行并自行备份。迁移脚本在遇到重复活跃借阅或 `total` 不足以扣减时会中止，需人工处理。
- 示例数据为虚构课程数据；测试依赖真实数据库实例与命令行客户端。`MYSQL_PWD` 非空时不要提交到仓库或脚本。

## 许可

MIT License，见 [LICENSE](LICENSE)。
