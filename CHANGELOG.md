# 更新记录

## 2026-12-31 · 数据库审计整改

本次整改针对 SQL 层的安全、一致性与文档真实性，所有行为变化都由真实 MySQL/MariaDB 回归测试覆盖。

### 安全与权限

- **全部视图、函数、存储过程、触发器改为 `SQL SECURITY INVOKER`**，并使用 `DEFINER=CURRENT_USER`（安装账号），移除对固定安装者账号或 SUPER 的依赖。回归验证：用临时账号安装后删除该账号，受限读者账号在默认库为空时跨库读取全部 10 个视图成功，应用账号调用全部函数与报表过程成功。
- **最小权限应用账号**：新增 `tools/install_app_user.py`，可重复执行，授予 `books.*` 的 `SELECT, INSERT, UPDATE, DELETE` 与每个例程的 `EXECUTE`，不授予 DDL、`GRANT OPTION`、`FILE`、`SUPER`。INVOKER 视图依赖调用者的表级 SELECT，INVOKER 例程依赖调用者的 EXECUTE；回归验证应用账号可完成借书、还书、遗失登记、改价审计、取消预约、读取全部视图，同时 `CREATE TABLE` 被拒绝。
- **用户表凭据与个人敏感列移除**：删除口令哈希列、证件号列与手机号列，用户表只保留业务资料字段；种子数据不再写入口令哈希。`v_user_safe_info` 只输出业务列，无需视图级脱敏。角色表删除装饰性权限字符串列，角色表只保留编号与名称；种子、视图与测试同步更新。

### 一致性与业务规则

- **同人同书唯一活跃借阅**：`book_borrow` 新增 STORED 生成列 `active_key = IF(borrow_status IN (0,2), 1, NULL)` 与唯一索引 `uk_borrow_active (user_id, book_id, active_key)`。同一用户同一本书同时最多一条未还或遗失记录；归还后 `active_key` 为 NULL，可重新借阅同一本书，历史行全部保留。
- **借期 30 天成为数据库约束**：`trg_before_borrow_check` 对任意来源的 `INSERT book_borrow` 校验 `due_date = borrow_date + INTERVAL 30 DAY`，错误信息“借期必须为30天（due_date = borrow_date + 30天）”。过程借书与直接插入同样受约束；种子历史统一为 30 天借期。
- **遗失扣减馆藏总量且不下溢**：`trg_auto_lose` 锁定图书行，先校验 `total` 存在且不小于 1，再执行 `total = total − 1` 并把借阅状态改为已遗失；`stock` 不变，库存口径 `stock = total − 未还数` 保持成立（遗失记录不再占用在架库存，也不计入馆藏总量）。数据已不一致（`total` 不足）时 SIGNAL 拒绝，状态与 `total` 均不变。
- **逾期口径消除双关**：`v_overdue_records` 改为只按 `due_date < CURDATE()` 判定未归还记录；`f_calc_fine` 的逾期天数按借出日 + 30 天（即 `due_date`）计算，不再使用第二次 30 天阈值。`trg_before_borrow_check` 的 30 天校验改名并加清晰注释，函数与视图使用一致的到期定义。
- **Top3 并列确定性**：`v_top_reader` 改用窗口函数 `DENSE_RANK() OVER (ORDER BY borrow_count DESC)` 并保留全部 `rank_no <= 3` 的并列行，同排名按 `user_id` 升序；`p_top_reader_report` 输出并列同名的全部行，不再用 `LIMIT` 截断并列。
- **分类资产不重复汇总**：`v_classify_assets` 只按直属分类连接在架图书（`k.classify_id = c.classify_id AND k.is_archived = 0`），父分类不再累加子分类图书；`p_generate_report` 使用同一口径。回归验证父子分类同时存在时各分类金额之和等于在架图书 `SUM(price*stock)`。
- **图书软归档**：`book` 增加 `is_archived`（默认 0，CHECK 0/1），新增 `p_archive_book(IN p_book_id, OUT p_msg)`；仍有未还借阅、图书不存在或已归档时拒绝。归档保留所有行与历史，只读视图/报表排除归档图书，借阅（触发器与存储过程）拒绝已归档图书，可显式恢复。没有实现物理删除路径，借阅历史仍由守卫禁止删除。
- **预约表诚实定位**：保留 `book_appoint` 为实验性表，README 与结构文档明确“不包含预约状态机、不提供取消/过期/通知流程”，没有添加虚假的预约触发器或过程；`chk_appoint_status` 仍校验状态取值。

### 入口、初始化与 SQL 模式

- **可移植入口**：新增 `tools/db_runner.py`，把 `tables → seed → views → functions → procedures → triggers → check` 拼接后经标准输入交给 `mysql` / `mariadb` 客户端，不再依赖客户端 `SOURCE` 的相对路径；任意工作目录可执行，并在脚本开头显式设置 sql_mode。
- **真实重置护栏**：`sql/reset.sql` 与 `sql/init.sql` 改为纯说明页加提示 `SELECT`，不含可执行删库/建表语句；直接喂给客户端不会改动数据库。唯一破坏性路径是 `python tools/db_runner.py reset --reset-local-books`，缺少显式旗标或目标主机不是回环地址时在连接前拒绝，返回非零。`init` 保留已有数据，示例数据仅在 `dept` 为空时写入。
- **显式 SQL 模式**：入口、测试连接与各 SQL 文件统一使用 `STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION`。
- **移除演示视图**：`v_demo_temp` 定义已删除，视图脚本末尾保留 `DROP VIEW IF EXISTS v_demo_temp` 以清理已有库中的残留对象，最终视图数为 10。
- **旧库迁移**：新增 `sql/migrations/20261231_audit_hardening.sql`，从上一版结构保留数据升级：条件式删除角色/用户旧列、添加归档列与 CHECK、预检重复活跃借阅后添加生成列和唯一索引、统一历史应还日期、为历史遗失记录补扣 `book.total`（不足时 SIGNAL 中止）。迁移后再运行 `python tools/db_runner.py init` 重载程序对象。`init` 本身不修改已有表结构。
- **CI 更新**：`.github/workflows/database.yml` 的初始化步骤改为 `python tools/db_runner.py init`（不再直接把说明页喂给客户端）。

### 文档与格式

- 重写 `README.md` 与 `docs/schema.md`：对象计数为 10 表、11 外键、9 CHECK、10 视图、4 函数、6 过程、9 触发器；补齐最小权限账号、迁移、软归档、实验性预约、事务边界、触发器 1442 限制、SQL 模式与残余风险说明。清理旧文档中的内部整改编号与工具署名式表述；`.editorconfig` 保持有效。

### 验证记录

- 本机真实环境：Windows、MariaDB 10.11.10（端口 3310）、Python 3.14.6、PyMySQL 1.1.2（依赖取自工作区课程依赖目录）。最终全量命令 `python -m unittest discover -s tests -v`：`Ran 72 tests in 96.586s`，`OK`，无失败、无错误、无跳过、无警告。本地未运行 MySQL 8.0，远端由 `Database CI` 运行同一套测试。
- 迁移脚本在同一 MariaDB 实例的临时旧结构库 `books_legacy` 上实测（不属于 `books`）：从上一版建表与种子数据升级、选中该库执行迁移、再把视图/函数/过程/触发器重载进该库。结果：`user` 仅保留 7 个业务列、`role` 仅 2 列、`book.is_archived` 存在、`book_borrow.active_key` 为 STORED 生成列且 `uk_borrow_active` 唯一索引存在；`bad_due = 0`；4 本书 `total/stock` 为 `999/998`、`1999/1998`、`499/498`、`500/499`（历史 3 条遗失各补扣 1，`stock` 不变，`stock = total − 未还数` 4/4 成立）；迁移后对象计数 10 视图、10 个 `SECURITY_TYPE=INVOKER` 例程、9 触发器、9 CHECK。再次执行迁移 `total` 不变（不重复补扣）。临时库验证后已删除。
- 本轮整改的本地提交与远端推送、GitHub Actions 的 MySQL 8.0 运行结果在交付报告中给出；仓库内不预写未发生的 CI 结论。

## 更早版本

初始课程项目：拆分 `init` 与 `reset` 入口、消除库存与状态绕过、调用方掌控事务、外键与约束补全、加入真实数据库集成测试与 MySQL 8 工作流。详情见 `README.md` 与 `docs/schema.md`。
