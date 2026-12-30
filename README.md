# 图书管理系统 · MySQL 数据库设计

一个可以直接重建、可以运行自动化测试的图书借阅数据库：覆盖藏书、借阅、归还、预约、遗失赔偿与价格审计。项目重点是 **InnoDB 关系建模、约束、视图、存储程序、触发器和事务并发控制**，不是带登录界面的 Web 系统。

- 数据库：MySQL 8 语法，InnoDB，`utf8mb4`
- 一键初始化：10 张表、9 条外键、8 个显式 `CHECK`、11 个视图、4 个函数、5 个存储过程、7 个触发器
- 验证：`unittest` 40 项集成测试全部通过（MariaDB 10.11.10 实测）
- 纯 SQL 数据层，无后端接口、无前端页面

## 目录

```text
mysql-library-management/
├─ sql/books.sql              # 完整初始化脚本：结构、示例数据、视图、程序、触发器
├─ tests/test_database.py     # 40 项数据库集成测试
├─ docs/schema.md             # 表、视图、函数、过程、触发器速查
├─ requirements-dev.txt
├─ LICENSE
└─ README.md
```

## 快速开始

需要本机已有 MySQL 8.0 或兼容的 MariaDB，以及 `mysql` / `mariadb` 命令行客户端。

> `sql/books.sql` 开头会执行 `DROP DATABASE IF EXISTS books`，随后重建数据库。**请不要在已有业务数据的实例上直接执行，也不要把数据库名随意改成别的库。**

### 1. 重建数据库

Git Bash、macOS 或 Linux：

```bash
mysql -u root -p --default-character-set=utf8mb4 < sql/books.sql
```

Windows cmd（PowerShell 的 `<` 不能直接用于原生命令，因此用 `cmd /c`）：

```powershell
cmd /c "mysql -u root -p --default-character-set=utf8mb4 < sql\books.sql"
```

成功时会看到初始化完成标记、表/视图计数以及各表示例行数。随后可检查：

```sql
USE books;
SHOW TABLES;
SELECT * FROM v_overdue_records;
SELECT * FROM v_classify_assets;
```

### 2. 运行集成测试

```bash
python -m pip install -r requirements-dev.txt
python -m unittest discover -s tests -v
```

测试会通过命令行客户端反复执行 `sql/books.sql`，每个会写入数据的用例都从干净基线开始，**同样会重建 `books` 库**。

连接参数通过环境变量传入，默认值适配本地 MySQL：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| `MYSQL_HOST` | `127.0.0.1` | 数据库地址 |
| `MYSQL_PORT` | `3306` | 端口，非默认端口必须显式设置 |
| `MYSQL_USER` | `root` | 具备建库、建用户权限的账号 |
| `MYSQL_PWD` | 空 | 密码；不要把真实密码提交到仓库 |
| `MYSQL_BIN` | `mysql` | `mysql`、`mariadb` 或它们的绝对路径 |

PowerShell 示例（MariaDB 10.11、Windows、端口 3307）：

```powershell
python -m pip install -r requirements-dev.txt
$env:MYSQL_HOST = "localhost"
$env:MYSQL_PORT = "3307"
$env:MYSQL_USER = "root"
$env:MYSQL_BIN = "C:\path\to\mariadb.exe\bin\mariadb.exe"  # 改成实际路径
python -m unittest discover -s tests -v
```

本次交付环境的结果：`Ran 40 tests in 148.841s — OK`。耗时主要来自每个写操作用例都重新建库；在不同磁盘和数据库版本上耗时会变化。

## 数据模型

```mermaid
erDiagram
    dept ||--o{ user : "1:N 属于"
    role ||--o{ user : "1:N 授予"
    book_classify ||--o{ book : "1:N 分类"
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
    }
    price_log {
        int log_id PK
        int book_id FK
        decimal old_price
        decimal new_price
        datetime change_time
    }
```

完整字段、默认值和索引见 [`sql/books.sql`](sql/books.sql) 与 [`docs/schema.md`](docs/schema.md)。

## 业务规则

### 库存与借阅状态机

- `stock` 表示当前可借数量，始终满足 `stock = total − 未归还 − 已遗失未赔偿`。
- 新增在借记录时库存自动减 1；库存为 0 时触发器拒绝借阅。
- 只有 `borrow_status = 0` 的借阅可以归还或登记遗失；归还后状态改为 `1` 并恢复库存，遗失后状态改为 `2`，库存**不**恢复。
- 归还/遗失日期不能早于借阅日期；同一借阅不能重复归还，也不能同时归还和遗失。
- 预约状态用 `CHECK` 限制在 `0/1/2`，馆藏价格、库存、是否附光盘、用户性别、赔偿金额同样有数据库约束。约束在应用层之外仍能阻止脏数据。
- 图书定价变化自动写入 `price_log`；价格未变化时不重复记账。

### 事务与并发

存储过程 `p_borrow_transaction` 把下列步骤放在同一事务中：

1. `SELECT ... FOR UPDATE` 锁定目标图书记录；
2. 校验图书存在且库存大于 0，否则显式 `ROLLBACK` 并返回具体原因；
3. 插入借阅记录，由触发器扣减库存；
4. 提交。

`SQLEXCEPTION` 由 `CONTINUE HANDLER` 捕获，记录 `MESSAGE_TEXT`、回滚并返回 `借阅失败：…`。测试专门覆盖了“外键错误发生在库存扣减之后”的回滚路径，以及两个连接并发抢最后一本时只有一个成功的结果。

示例：

```sql
SET @msg = '';
CALL books.p_borrow_transaction(1, 1, @msg);
SELECT @msg;
```

### 示例数据

`sql/books.sql` 会写入 3 个部门、3 个角色、4 个用户、3 个分类、4 本书及 17 条借阅等示例记录，用来验证统计、逾期、赔偿和触发器。用户表中的 `password` 是 BCrypt 哈希（`$2b$…`）而不是明文 `123456`；**这只是避免在数据库教程项目中保存明文示例值，本项目没有登录功能，该哈希不构成身份认证方案。**

## 数据库对象

| 类型 | 数量 | 内容 |
| --- | ---: | --- |
| 基础表 | 10 | `dept`、`role`、`user`、`book_classify`、`book`、`book_borrow`、`book_return`、`book_appoint`、`book_lose`、`price_log` |
| 外键 | 9 | 部门/角色→用户、分类→图书、用户/图书→借阅、借阅→归还/遗失、用户/图书→预约、图书→价格日志 |
| 显式 CHECK | 8 | 性别、价格非负、0≤库存≤馆藏、光盘标记、借阅状态/日期、预约状态、赔偿非负 |
| 视图 | 11 | 用户安全信息、借阅与归还明细、借阅状态、逾期、读者借阅统计、图书热度、Top3、分类资产等 |
| 函数 | 4 | 阶梯滞纳金、押金、借阅次数、逾期天数 |
| 存储过程 | 5 | 4 个游标报表 + 事务借书 |
| 触发器 | 7 | 借出扣库存、库存校验、归还校验/入库、遗失校验/改状态、价格审计 |

函数与视图速览：

- `f_calc_fine(borrow_date, return_date)`：借期 30 天。逾期 1–10 天 0.5 元/天；11–30 天部分 1 元/天；超过 30 天部分 2 元/天，分段累计。`return_date = NULL` 用 `CURDATE()` 估算。
- `f_calc_deposit(book_id)`：定价 × 1.5，图书不存在返回 0。
- `f_get_borrow_count(user_id)`：个人总借阅次数；`f_is_overdue(borrow_id)`：仅未归还且超过到期日时返回天数。
- `v_classify_assets`：每类图书种类数、总册数、定价 × 库存金额。
- `v_top_reader`：借阅次数前三名；`v_user_safe_info` / `user_info_view` 不输出 `password`、`id_card`。

更细的字段说明见 [`docs/schema.md`](docs/schema.md)。

## 测试覆盖

`tests/test_database.py` 共 40 项，全部通过：

- 结构：10 表、11 视图、4 函数、5 过程、7 触发器、9 外键、8 个命名 CHECK 精确存在；
- 初始化数据：行数、库存守恒、已还/遗失一致性、BCrypt 格式；
- 约束：非法性别、负价格、库存越界、非法光盘/借阅/预约状态、到期早于借出、负赔偿全部拒绝；
- 函数：滞纳金 7 个边界值（0、1、10、11、30、31 天等）、押金、借阅次数、动态逾期；
- 视图：Top3、分类资产、热度含零值、安全视图不泄露敏感列；
- 触发器：借出扣减、零库存拒绝、归还恢复、遗失不恢复、重复/提前/未知借阅拒绝、价格审计去重；
- 过程：借书成功、缺书/零库存/外键异常全部回滚；
- 并发：`threading.Barrier` 两线程各持连接争最后一本，仅 1 个成功且库存/记录一致；
- 报表：四个游标报表的结果集内容与非零滞纳金。

## 已知范围

- 目标语法为 MySQL 8；本次真实运行版本是 **MariaDB 10.11.10**，不声称已在 MySQL 8 上实测。
- 项目只包含数据库层，不含 Servlet/Spring 接口或界面，也不处理登录鉴权。
- 示例数据是静态的。到期、逾期、滞纳金报表使用数据库当前日期计算，**示例借阅的到期日固定在 2026 年末附近**，跨日期查询得到的天数和金额会变化。
- `sql/books.sql` 会无条件删库重建，不具备生产迁移或备份能力。
- 测试依赖可用的数据库实例和命令行客户端，不是无外部依赖的单元测试。
- MariaDB/MySQL 的 `SHOW CREATE PROCEDURE` 会显示测试时使用的 `DEFINER=root@…`；换账号部署后由数据库引擎按新权限重建即可。

## 数据与许可

免费开源脚本用于学习数据库设计。示例姓名、借号、借阅行为为虚构课程数据；书名、作者、出版社与 ISBN 属于公开书目信息。`id_card`、`phone` 列可空，示例中不包含真实个人证件或联系方式。

MIT License，见 [LICENSE](LICENSE)。
