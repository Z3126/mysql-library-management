# 图书管理系统 · MySQL 数据库设计

[![Database CI](https://github.com/Z3126/mysql-library-management/actions/workflows/database.yml/badge.svg?branch=main)](https://github.com/Z3126/mysql-library-management/actions/workflows/database.yml)

一个纯 SQL 的图书借阅数据库：覆盖藏书、借阅、归还、预约、遗失赔偿与价格审计，可以在 MySQL 8 / MariaDB 10.11 上从空库初始化并运行集成测试。项目重点是 InnoDB 关系建模、约束、触发器、存储程序和由调用方掌控的事务，不包含后端接口、登录或前端页面。

## 为什么做这个

它最初是一门数据库课程的作业：把建库、示例数据、视图、存储过程和触发器塞在一个 `sql/books.sql` 里，功能能演示，但脚本开头会直接 `DROP DATABASE`，库存和借阅状态可以绕过触发器直接改，存储过程内部还私自提交事务。这次整改把初始化与销毁拆开，把状态机和外键收进数据库约束，把事务控制交回调用方，并补上真实数据库上的回归测试和 MySQL 8 CI。目的是练习和展示 SQL、事务、约束与测试能力，这不是生产系统，也没有迁移、备份或权限体系。

## 目录

```text
mysql-library-management/
├─ sql/
│  ├─ init.sql                 # 安全初始化入口：建库可选、不删除已有数据
│  ├─ reset.sql                # 仅限本地课程库：DROP DATABASE books 后重建
│  ├─ tables.sql               # 10 张表、11 条外键、8 个命名 CHECK
│  ├─ seed.sql                 # 仅在 dept 为空时写入示例数据
│  ├─ views.sql                # 11 个视图
│  ├─ functions.sql            # 4 个函数
│  ├─ procedures.sql           # 4 个报表过程 + 借书步骤（不含事务控制）
│  ├─ triggers.sql             # 9 个触发器：库存联动、状态机守卫、价格审计
│  └─ check.sql                # 对象计数与行数自检
├─ tests/test_database.py      # 56 项数据库集成测试（unittest）
├─ examples/borrow_transaction_demo.py  # 调用方 START TRANSACTION / COMMIT / ROLLBACK 示例
├─ docs/schema.md              # 字段、对象、事务与约束速查
├─ .github/workflows/database.yml       # MySQL 8.0 服务容器 + 集成测试
├─ .github/dependabot.yml
├─ requirements-dev.txt        # PyMySQL、cryptography（仅测试需要）
├─ CHANGELOG.md
├─ .editorconfig
├─ LICENSE
└─ README.md
```

## 快速开始

需要本机已有正在运行的 MySQL 8.0 或 MariaDB 10.11，以及 `mysql` / `mariadb` 命令行客户端（脚本使用客户端的 `SOURCE` 命令和 `DELIMITER`）。仓库根目录下的命令可以直接复制执行；**必须在仓库根目录执行**，因为 `init.sql` / `reset.sql` 里的 `SOURCE` 路径是相对当前工作目录的。

### 两个入口的区别

| 入口 | 对数据库做什么 | 什么时候用 |
| --- | --- | --- |
| `sql/init.sql` | `CREATE DATABASE IF NOT EXISTS books`；只创建缺失的表（`CREATE TABLE IF NOT EXISTS`）；不执行 `DROP DATABASE` / `DROP TABLE` / `TRUNCATE` / `DELETE`；示例数据只在 `dept` 为空时写入；视图、函数、存储过程、触发器按仓库当前定义重建 | 首次初始化，或在保留已有表数据的前提下重新载入程序对象 |
| `sql/reset.sql` | 第一条可执行语句是 `DROP DATABASE IF EXISTS books`，随后重新创建 `books` 并写入示例数据 | **仅限本地课程 / 专用测试实例**；执行前确认库名就是 `books`，且其中没有需要保留的数据 |

> `reset.sql` 会删掉整个 `books` 库，包括全部表、数据和程序对象。不要对共享、生产或存有任何需要保留数据的实例执行，也不要把库名改成别的业务库名。

两个入口内部的载入顺序相同：

```text
tables.sql → seed.sql → views.sql → functions.sql → procedures.sql → triggers.sql → check.sql
```

`seed.sql` 必须在 `triggers.sql` 之前：示例借阅、归还、遗失记录是按最终状态直接写入历史表的，触发器创建后再写会被当作一次新的借出或归还。单独重复执行 `seed.sql`、`views.sql`、`functions.sql`、`procedures.sql`、`triggers.sql` 不会清空表数据（`seed.sql` 在 `dept` 非空时整段跳过）。

### 1. 初始化

Git Bash、macOS 或 Linux：

```bash
mysql --protocol=TCP -u root -p --default-character-set=utf8mb4 < sql/init.sql
```

Windows cmd（PowerShell 的原生重定向 `<` 不可用，用 `cmd /c`）：

```powershell
cmd /c "mysql --protocol=TCP -u root -p --default-character-set=utf8mb4 < sql\init.sql"
```

如果账号在本地实例上没有密码，去掉 `-p`。成功后 `check.sql` 会输出“初始化完成”、数据库名、字符集、对象计数和各表行数。随后可以检查：

```sql
USE books;
SHOW TABLES;
SELECT * FROM v_overdue_records;
SELECT * FROM v_classify_assets;
```

重复执行 `init.sql` 是允许的：已有数据不会被删除，示例数据也不会重复插入；同名视图、函数、存储过程、触发器会被替换为仓库里的当前定义。

只想销毁并重建**本地课程库**时，用 `reset.sql`（同样在仓库根目录执行）：

```bash
mysql --protocol=TCP -u root -p --default-character-set=utf8mb4 < sql/reset.sql
```

```powershell
cmd /c "mysql --protocol=TCP -u root -p --default-character-set=utf8mb4 < sql\reset.sql"
```

#### 从旧版 `books.sql` 升级

旧版的 `sql/books.sql` 已删除。`init.sql` 里的 `CREATE TABLE IF NOT EXISTS` **不会修改已存在的表结构**：如果你的本机还留着旧版创建的 `books` 库，单跑 `init.sql` 只会重建视图、函数、存储过程、触发器和缺失的表，不会给旧表补上 `book_classify.parent_id` 的可空自引用外键，也不会给旧库补上 `price_log.book_id` 或其余显式 `ON DELETE RESTRICT`。旧库只是本地课程数据时，用 `reset.sql` 重建（会丢失旧库数据）；需要保留旧表数据时，请自己写 `ALTER TABLE` 迁移，再执行 `init.sql` 重载程序对象。`init.sql` 不是迁移工具。

### 2. 运行集成测试

```bash
python -m pip install -r requirements-dev.txt
python -m unittest discover -s tests -v
```

测试通过命令行客户端反复执行 `sql/reset.sql`，每个会写数据的用例都从干净基线开始，**因此同样会重建 `books` 库**。不要把测试指向存有需要保留数据的实例。

连接参数从环境变量读取：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `MYSQL_HOST` | `127.0.0.1` | 数据库地址 |
| `MYSQL_PORT` | `3306` | 端口；非默认端口必须显式设置 |
| `MYSQL_USER` | `root` | 需要建库、建表、创建程序对象和修改数据的账号 |
| `MYSQL_PWD` | 空 | 口令；不要把真实口令提交到仓库。非空时测试把它注入子进程环境，不写进命令行 |
| `MYSQL_BIN` | `mysql` | `mysql`、`mariadb` 或它们的绝对路径；Linux / macOS 默认命令即可 |

测试代码只用 `MYSQL_BIN`，不调用 `mysqldump`，不依赖 Windows 专属命令或路径。`cryptography` 是给 MySQL 8 默认认证插件 `caching_sha2_password` 用的，MariaDB 本机验证时没有它也能跑。

PowerShell 示例（MariaDB 10.11、Windows、自定义端口 3317、客户端不在 PATH 中）：

```powershell
python -m pip install -r requirements-dev.txt
$env:MYSQL_HOST = "127.0.0.1"
$env:MYSQL_PORT = "3317"
$env:MYSQL_USER = "root"
$env:MYSQL_PWD = ""   # 有口令时填写本机口令，不要提交
$env:MYSQL_BIN = "C:\path\to\mariadb-10.11.10-winx64\bin\mariadb.exe"  # 改成实际路径
python -m unittest discover -s tests -v
```

本机实测（2026-12-31 19:43，Windows，MariaDB 10.11.10，端口 3317，Python 3.14.6，按 `requirements-dev.txt` 新安装的 PyMySQL 1.1.2 + cryptography 51.0.1）：

```text
Ran 56 tests in 50.578s

OK
```

耗时主要来自每个写操作用例都重新建库，换磁盘或数据库版本会变化。登录用户表中的口令是 BCrypt 格式的示例哈希；项目没有登录功能，这个哈希不构成认证方案。

### 3. 调用方掌控事务的借书示例

`p_borrow_transaction` 内部只做加锁读取、校验和插入借阅记录，**没有** `START TRANSACTION` / `COMMIT` / `ROLLBACK`。调用方自己开启事务，按过程返回的消息决定提交还是回滚：

```sql
START TRANSACTION;
CALL p_borrow_transaction(1, 1, @msg);
SELECT @msg;
-- @msg 以“借阅成功”开头就 COMMIT，否则 ROLLBACK
COMMIT;   -- 或 ROLLBACK;
```

Python 示例（使用环境变量连接，默认把书 1 借给用户 1）：

```bash
python examples/borrow_transaction_demo.py 1 1
```

脚本里 `START TRANSACTION`、`CALL`、`SELECT @msg`、`COMMIT` / `ROLLBACK` 都由调用方代码执行。直接在 `autocommit=1` 的连接里单条 `CALL` 也能跑，但成功语句会立即提交，调用方先做的修改不会被同一事务保护，因此演示和测试都显式开启事务。

## 数据模型

```mermaid
erDiagram
    dept ||--o{ user : "1:N 属于"
    role ||--o{ user : "1:N 授予"
    book_classify ||--o{ book : "1:N 分类"
    book_classify ||--o{ book_classify : "父子分类"
    user ||--o{ book_borrow : "1:N 借阅"
    book ||--o{ book_borrow : "1:N 被借"
    user ||--o{ book_appoint : "1:N 预约"
    book ||--o{ book_appoint : "1:N 被预约"
    book_borrow ||--o| book_return : "1:0..1 归还"
    book_borrow ||--o| book_lose : "1:0..1 遗失"
    book ||--o{ price_log : "1:N 价格变更"

    user {
        int user_id PK
        varchar user_name
        varchar login_name UK
        varchar password "BCrypt示例哈希"
        varchar id_card "可空"
        varchar phone "可空"
        varchar gender
        int dept_id FK
        int role_id FK
    }
    book {
        int book_id PK
        varchar book_name
        varchar author
        decimal price
        tinyint has_cd
        int classify_id FK
        int total
        int stock
        varchar isbn UK
    }
    book_borrow {
        int borrow_id PK
        int user_id FK
        int book_id FK
        date borrow_date
        date due_date
        tinyint borrow_status "0未还 1已还 2遗失"
    }
    book_return {
        int return_id PK
        int borrow_id FK "唯一"
        date return_date
    }
    book_lose {
        int lose_id PK
        int borrow_id FK "唯一"
        date lose_date
        decimal compensate
    }
    book_appoint {
        int appoint_id PK
        int user_id FK
        int book_id FK
        datetime appoint_time
        tinyint appoint_status
    }
    dept {
        int dept_id PK
        varchar dept_name UK
    }
    role {
        int role_id PK
        varchar role_name UK
    }
    book_classify {
        int classify_id PK
        varchar classify_name UK
        int parent_id "FK, 可空(NULL=顶级)"
    }
    price_log {
        int log_id PK
        int book_id FK
        decimal old_price
        decimal new_price
        datetime change_time
    }
```

完整字段、默认值和索引见 [`sql/tables.sql`](sql/tables.sql) 与 [`docs/schema.md`](docs/schema.md)。

## 业务规则

### 库存与借阅状态机

- `stock` 表示当前可借数量，口径是 `stock = total − 该图书 borrow_status IN (0, 2) 的借阅行数`（未归还和已遗失都占用馆藏，已归还释放库存）。
- 新增借阅记录时触发器先校验库存、再扣 1；库存为 0 时拒绝借阅。
- 只有 `borrow_status = 0` 的借阅可以归还或登记遗失：归还写入 `book_return`，触发器把状态改为 `1` 并恢复库存 +1；遗失写入 `book_lose`，触发器把状态改为 `2`，库存不恢复。
- 正常路径不双补库存：归还只在 `trg_auto_return` 里加 1 一次；遗失不加库存；状态触发器放行由归还/遗失登记触发的那一次 `0→1` / `0→2`，但拒绝其他直接状态变更。
- **防绕过（P0-05）**：直接 `UPDATE book_borrow SET borrow_status = ...`（任何直接流转，包括 `0→1`、`0→2`、`1→0`、`3→0`）被 `trg_borrow_status_guard` 以 `SIGNAL SQLSTATE '45000'`（客户端 errno 1644）拒绝；直接修改借阅行的 `user_id` / `book_id` 也被拒绝；直接 `DELETE FROM book_borrow` 被 `trg_borrow_delete_guard` 无条件拒绝，保留借阅历史。被拒语句不改变状态、库存和行数。
- 归还/遗失日期不能早于借阅日期；同一借阅不能重复归还，也不能同时归还和遗失（`book_return.borrow_id` / `book_lose.borrow_id` 唯一 + 写入前校验）。
- 图书定价变化自动写入 `price_log`；价格未变化时不重复记账。

### 外键与引用

共 11 条外键，全部显式 `ON DELETE RESTRICT`：

```text
user.dept_id → dept.dept_id
user.role_id → role.role_id
book_classify.parent_id → book_classify.classify_id   （自引用，NULL 表示顶级分类）
book.classify_id → book_classify.classify_id
book_borrow.user_id → user.user_id
book_borrow.book_id → book.book_id
book_return.borrow_id → book_borrow.borrow_id
book_appoint.user_id → user.user_id
book_appoint.book_id → book.book_id
book_lose.borrow_id → book_borrow.borrow_id
price_log.book_id → book.book_id
```

行为：插入/更新不存在的父分类失败（errno 1452）；删除仍有子分类的父分类失败（errno 1451），先删子分类后才允许删父分类；删除被借阅、预约、归还、遗失或价格日志引用的用户/图书/部门/角色同样被外键拒绝。`book_classify.parent_id` 原先用 `0` 表示顶级，现在改为可空，顶级分类写 `NULL`、非顶级写存在的父分类编号。

### 约束

8 个显式命名 `CHECK`：用户性别、图书定价非负、`0 ≤ stock ≤ total`、光盘标记 0/1、借阅状态 0/1/2、到期日不早于借出日、预约状态 0/1/2、遗失赔偿非负。约束在应用层之外仍能阻止脏数据。

### 事务与并发

`p_borrow_transaction(IN p_user_id, IN p_book_id, OUT p_msg)` 的步骤：

1. 调用方 `START TRANSACTION`；
2. 过程内 `SELECT stock ... FOR UPDATE` 锁定目标图书行；
3. 图书不存在或库存不足时把原因写入 `p_msg` 并提前返回（不提交、不回滚）；
4. 否则插入借阅记录，由 `trg_before_borrow_check` / `trg_auto_borrow` 校验并扣减库存；
5. `SQLEXCEPTION` 由 `CONTINUE HANDLER` 捕获，把 `MESSAGE_TEXT` 写入 `p_msg`（前缀“借阅失败：”）并提前返回；失败语句本身由数据库回滚；
6. 调用方读取 `@msg`：以“借阅成功”开头则 `COMMIT`，否则 `ROLLBACK`（失败时同时释放行锁）。

过程里没有事务控制语句，因此不会隐式提交或回滚调用方在 `CALL` 之前做的修改。测试覆盖：调用方 `ROLLBACK` 时借阅与库存一起撤销、调用方 `COMMIT` 后借阅落库、失败时调用方先做的修改仍在并可回滚、外键异常后回滚干净，以及两个连接并发抢最后一本时仅一个成功。

示例数据：3 个部门、3 个角色、4 个用户、3 个分类（顶级 `parent_id` 为 `NULL`）、4 本书、17 条借阅、10 条归还、6 条预约、3 条遗失；`price_log` 初始为空。用户 `password` 是 BCrypt 哈希（`$2b$…`）而不是明文。

## 数据库对象

| 类型 | 数量 | 内容 |
| --- | ---: | --- |
| 基础表 | 10 | `dept`、`role`、`user`、`book_classify`、`book`、`book_borrow`、`book_return`、`book_appoint`、`book_lose`、`price_log` |
| 外键 | 11 | 用户→部门/角色、分类→父分类（自引用）、图书→分类、借阅→用户/图书、归还/遗失→借阅、预约→用户/图书、价格日志→图书，全部 `ON DELETE RESTRICT` |
| 显式 CHECK | 8 | 性别、价格非负、库存范围、光盘标记、借阅状态/日期、预约状态、赔偿非负 |
| 视图 | 11 | 安全用户信息、借阅明细、逾期、读者统计、图书热度、Top3、分类资产等 |
| 函数 | 4 | 阶梯滞纳金、押金、借阅次数、逾期天数 |
| 存储过程 | 5 | 4 个只读游标报表 + `p_borrow_transaction`（借书步骤，事务由调用方掌控） |
| 触发器 | 9 | 借出校验/扣库存、借阅状态与删除守卫、归还校验/入库/改状态、遗失校验/改状态、价格审计 |

函数与视图速览：

- `f_calc_fine(borrow_date, return_date)`：借期 30 天。逾期 1–10 天 0.5 元/天；11–30 天部分 1 元/天；超过 30 天部分 2 元/天，分段累计。`return_date = NULL` 用 `CURDATE()` 估算。
- `f_calc_deposit(book_id)`：定价 × 1.5，图书不存在返回 0。
- `f_get_borrow_count(user_id)`：个人总借阅次数；`f_is_overdue(borrow_id)`：仅未归还且超过到期日时返回天数。
- `v_classify_assets`：每类图书种类数、总册数、定价 × 库存金额。
- `v_top_reader`：借阅次数前三名（次数相同按 `user_id` 升序）；`v_user_safe_info` / `user_info_view` 不输出 `password`、`id_card`。

更细的字段说明见 [`docs/schema.md`](docs/schema.md)。

## 测试覆盖

`tests/test_database.py` 共 56 项，运行于真实数据库连接与命令行客户端之上：

| 测试类 | 数量 | 覆盖点 |
| --- | ---: | --- |
| `SchemaTests` | 4 | 10 表、11 视图、4 函数、5 过程、9 触发器、11 外键、8 个命名 CHECK 精确存在 |
| `SeedDataTests` | 5 | 示例行数、库存守恒 `total − stock = 未还 + 遗失`、已还/遗失与子表一致、BCrypt 格式、顶级分类 `parent_id IS NULL` |
| `CheckConstraintTests` | 5 | 非法性别、负价格、库存越界、非法光盘/借阅/预约状态、到期早于借出、负赔偿全部拒绝 |
| `FunctionTests` | 5 | 滞纳金边界（0/1/10/11/30/31 天等）、押金、借阅次数、动态逾期 |
| `ViewTests` | 6 | Top3（并列按 `user_id` 排序）、分类资产、热度含零值、借阅统计含零、连接视图形状、安全视图不泄露敏感列 |
| `ForeignKeyTests` | 5 | 11 条外键元数据与源码显式 `ON DELETE RESTRICT`、不存在的父分类插入/更新失败、删除有子分类的父节点被拒、删除被引用用户/角色/部门/图书被拒、`price_log` 外键阻止删除被审计图书 |
| `InventoryConsistencyTests` | 4 | 直接改 `borrow_status`（含 0→1、0→2、1→0、3→0、3→1）被拒且状态/库存不变；直接改借阅人/图书被拒；直接删除借阅行被拒且库存不变；正常归还和遗失路径成功且不双补库存 |
| `TransactionControlTests` | 4 | 过程不提交调用方事务、调用方 `COMMIT` 才持久化、失败保留调用方先前修改、失败时 `ROLLBACK` 后无残留 |
| `TriggerAndProcedureTests` | 12 | 借出扣减、零库存拒绝、归还恢复、遗失不恢复、重复/提前/未知借阅拒绝、价格审计去重、过程成功/缺书/零库存/外键异常回滚、两连接并发争最后一本仅一个成功 |
| `InitScriptSafetyTests` | 2 | `init.sql` 安全部分无删库/删表/清空语句、`reset.sql` 有显著警示；重复执行 `init.sql` 保留已有数据与对象 |
| `ReportTests` | 4 | 四个游标报表的结果集内容与非零滞纳金 |

测试入口是常量 `RESET_SQL = sql/reset.sql`；`InitScriptSafetyTests` 额外验证 `INIT_SQL` 的幂等与安全语义。

## 环境矩阵

| 环境 | 版本 | 状态 | 证据 |
| --- | --- | --- | --- |
| 本机 Windows | MariaDB 10.11.10、Python 3.14.6、PyMySQL 1.1.2 + cryptography 51.0.1 | 已实测：`Ran 56 tests in 50.578s — OK` | 2026-12-31 19:43 本机运行记录 |
| GitHub Actions（`Database CI`） | Ubuntu、MySQL 8.0 服务容器、Python 3.12 | 已配置，状态以仓库顶部的 Actions badge 和 Actions 运行记录为准 | [`.github/workflows/database.yml`](.github/workflows/database.yml)；本机没有 Docker daemon，未在本地运行 MySQL 8.0，不预先宣称 CI 通过 |

CI 工作流在 `push` 到 `main`、`pull_request` 到 `main` 和手动 `workflow_dispatch` 时触发：启动 `mysql:8.0` 服务容器并配置 `mysqladmin ping` 健康检查，安装 `requirements-dev.txt` 与 MySQL 客户端，执行 `sql/init.sql` 安全初始化，然后运行 `python -m unittest discover -s tests -v`。`MYSQL_PWD` 由工作流注入一次性 CI 测试口令（不是真实个人口令）；测试和 `mysql` 客户端都从环境变量读取。

## 已知范围

- 语法目标是 MySQL 8.0 和 MariaDB 10.11；本机真实运行的是 **MariaDB 10.11.10**。MySQL 8.0 通过 GitHub Actions 配置验证，首次远端结果以 Actions 记录为准，本文不把未观察到的 CI 结果写成通过。
- 库存防绕过只覆盖借阅状态与借阅行：`book.stock` / `book.total` 仍是可写的馆藏管理字段，管理员直接调整库存没有被状态机触发器拦截（`CHECK` 只保证 `0 ≤ stock ≤ total`）。要封死所有库存改写需要另加库存调整流水或触发器，本项目没有做。
- `init.sql` 不修改已存在的表结构，不是迁移工具；旧版本地 `books` 库需要按上面的“从旧版 books.sql 升级”处理。
- 项目只包含数据库层，不含 Servlet/Spring 接口或界面，也不处理登录鉴权。
- 示例数据是静态的。到期、逾期、滞纳金报表使用数据库当前日期计算，示例借阅的到期日固定在 2026 年末附近，跨日期查询得到的天数和金额会变化。
- 测试依赖可用的数据库实例和命令行客户端，不是无外部依赖的单元测试。
- `SHOW CREATE PROCEDURE` 等会显示执行脚本时的 `DEFINER`；换账号部署时由数据库引擎按新权限重建即可。

## 数据与许可

免费开源脚本用于学习数据库设计。示例姓名、借号、借阅行为为虚构课程数据；书名、作者、出版社与 ISBN 属于公开书目信息。`id_card`、`phone` 列可空，示例中不包含真实个人证件或联系方式。

MIT License，见 [LICENSE](LICENSE)。
