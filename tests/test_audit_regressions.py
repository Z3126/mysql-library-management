"""数据库审计整改回归测试（真实 MySQL/MariaDB）。

覆盖：视图/例程 SQL SECURITY INVOKER 与无固定定义者依赖、最小权限应用账号、
PII 列移除、同人同书唯一在借、借期 30 天约束、遗失减馆藏、预约文档口径、
权限装饰列移除、图书软归档、分类不重复计价、逾期与借期口径、Top3 并列、
v_demo_temp 移除、可移植初始化入口与 reset 护栏、显式 SQL 模式。
"""

from __future__ import annotations

import os
import re
import subprocess
import sys
import unittest
from decimal import Decimal
from pathlib import Path

import pymysql

from test_database import (
    DATABASE, HOST, INIT_SQL, MYSQL_BIN, PASSWORD, PORT, RESET_SQL, ROOT,
    SQL_DIR, USER, DatabaseTestCase, connect,
)

RUNNER = ROOT / "tools" / "db_runner.py"
INSTALLER = ROOT / "tools" / "install_app_user.py"
APP_USER = "audit_app"
APP_PASSWORD = "Audit_app_test_pw_2026!"
READER_USER = "audit_reader"
READER_PASSWORD = "Audit_reader_test_pw_2026!"
DEFINER_USER = "audit_definer"
DEFINER_PASSWORD = "Audit_definer_test_pw_2026!"

VIEW_COUNT = 10
SQL_MODE = (
    "STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,"
    "ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION"
)


def runner_env(user=USER, password=PASSWORD, extra=None):
    env = os.environ.copy()
    env.update({
        "MYSQL_HOST": HOST,
        "MYSQL_PORT": str(PORT),
        "MYSQL_USER": user,
        "MYSQL_PWD": password,
        "MYSQL_BIN": MYSQL_BIN,
        "PYTHONIOENCODING": "utf-8",
    })
    if extra:
        env.update(extra)
    return env


def run_runner(*args, user=USER, password=PASSWORD, timeout=180):
    return subprocess.run(
        [sys.executable, str(RUNNER), *args],
        cwd=str(ROOT), env=runner_env(user, password),
        capture_output=True, text=True, encoding="utf-8", errors="replace",
        timeout=timeout,
    )


def run_installer(*args, extra_env=None, timeout=120):
    return subprocess.run(
        [sys.executable, str(INSTALLER), *args],
        cwd=str(ROOT), env=runner_env(extra=extra_env),
        capture_output=True, text=True, encoding="utf-8", errors="replace",
        timeout=timeout,
    )


def app_connect(user, password, database=None):
    return pymysql.connect(
        host=HOST, port=PORT, user=user, password=password, database=database,
        charset="utf8mb4", autocommit=True,
    )


def quoted(user, host="%") -> str:
    return "'" + user.replace("'", "''") + "'@'" + host.replace("'", "''") + "'"


def quoted_param(user, host="%") -> str:
    """与 pymysql 参数化 execute 搭配：SQL 文本里的字面量 % 必须写成 %%。"""
    return quoted(user, host).replace("%", "%%")


class AuditRegressionTests(DatabaseTestCase):
    reset_each = True

    def drop_user(self, user, host="%"):
        self.execute(f"DROP USER IF EXISTS {quoted(user, host)}")

    def install_app(self, user=APP_USER, password=APP_PASSWORD, host="%"):
        result = run_installer(
            "--app-user", user, "--app-host", host,
            "--app-password", password, "--database", DATABASE,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def view_names(self):
        return {
            r[0] for r in self.rows(
                "SELECT TABLE_NAME FROM information_schema.VIEWS WHERE TABLE_SCHEMA=%s",
                DATABASE,
            )
        }

    # ---------- 视图与例程：INVOKER 与定义者无关 ----------
    def test_all_views_are_invoker_and_have_no_fixed_definer(self):
        self.cur.execute(
            "SELECT TABLE_NAME, SECURITY_TYPE, DEFINER FROM information_schema.VIEWS "
            "WHERE TABLE_SCHEMA=%s ORDER BY TABLE_NAME", (DATABASE,))
        views = self.cur.fetchall()
        self.assertEqual(len(views), VIEW_COUNT, views)
        for name, security, definer in views:
            with self.subTest(view=name):
                self.assertEqual(security, "INVOKER")
                # DEFINER=CURRENT_USER 由安装账号决定，不是写死的网络账号
                self.assertTrue(str(definer).startswith("root@") or str(definer).startswith("audit_definer@"), definer)
        for routine in self.rows(
            "SELECT ROUTINE_NAME, SECURITY_TYPE FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA=%s",
            DATABASE,
        ):
            with self.subTest(routine=routine[0]):
                self.assertEqual(routine[1], "INVOKER")

    def test_objects_work_after_installer_definer_is_dropped_and_from_another_account(self):
        # MySQL 8 会保护 SYSTEM_USER（如 root）创建的存储对象，非 SYSTEM_USER 账号
        # 不能 DROP 这些对象。先由 root 清掉上一轮安装留下的视图/例程/触发器，
        # 让 audit_definer 执行的是“受限账号全新安装”，而不是接管 root 的对象。
        self.drop_program_objects()
        # MySQL 8 默认开启 binlog；此时创建存储函数/触发器要求创建者具有
        # SET_USER_ID/SUPER，或服务端临时开启 log_bin_trust_function_creators。
        # 后者是仅为“受限账号能否安装函数与触发器”而设的测试前置条件，测试后恢复。
        log_bin, trust_creators = self.rows(
            "SELECT @@GLOBAL.log_bin, @@GLOBAL.log_bin_trust_function_creators")[0]
        relax_trust = bool(log_bin) and not bool(trust_creators)
        if relax_trust:
            self.execute("SET GLOBAL log_bin_trust_function_creators = 1")
        self.drop_user(DEFINER_USER)
        self.drop_user(READER_USER)
        self.drop_user(APP_USER)
        try:
            self.execute(
                f"CREATE USER {quoted_param(DEFINER_USER)} IDENTIFIED BY %s", DEFINER_PASSWORD)
            self.execute(f"GRANT ALL PRIVILEGES ON `{DATABASE}`.* TO {quoted(DEFINER_USER)}")
            self.execute("FLUSH PRIVILEGES")
            result = run_runner("init", user=DEFINER_USER, password=DEFINER_PASSWORD)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.execute(f"DROP USER {quoted(DEFINER_USER)}")
            self.install_app()

            self.execute(
                f"CREATE USER {quoted_param(READER_USER)} IDENTIFIED BY %s", READER_PASSWORD)
            self.execute(f"GRANT SELECT ON `{DATABASE}`.* TO {quoted(READER_USER)}")
            self.execute("FLUSH PRIVILEGES")

            # 换一个受限账号、默认库不是 books，跨库读取全部视图
            reader = app_connect(READER_USER, READER_PASSWORD, database=None)
            try:
                cur = reader.cursor()
                cur.execute("SELECT DATABASE()")
                self.assertIsNone(cur.fetchone()[0])
                for view in sorted(self.view_names()):
                    with self.subTest(view=view):
                        cur.execute(f"SELECT * FROM `{DATABASE}`.`{view}` LIMIT 1")
                        cur.fetchall()
                cur.execute("USE `books`")
                cur.execute("SELECT COUNT(*) FROM v_borrow_info")
                self.assertEqual(cur.fetchone()[0], 17)
                cur.execute("SELECT COUNT(*) FROM v_top_reader")
                self.assertGreaterEqual(cur.fetchone()[0], 3)
            finally:
                reader.close()

            # 例程同样是 INVOKER：定义者账号已删除，应用账号仍能执行全部例程
            app = app_connect(APP_USER, APP_PASSWORD, database=DATABASE)
            try:
                cur = app.cursor()
                for fn_sql in (
                    "SELECT f_calc_fine('2026-11-01','2026-12-02')",
                    "SELECT f_calc_deposit(1)",
                    "SELECT f_get_borrow_count(1)",
                    "SELECT f_is_overdue(1)",
                ):
                    cur.execute(fn_sql)
                    cur.fetchall()
                for proc in ("p_generate_report", "p_top_reader_report", "p_overdue_users", "p_book_lose_report"):
                    cur.execute(f"CALL `{proc}`()")
                    while cur.nextset():
                        pass
            finally:
                app.close()
        finally:
            if relax_trust:
                self.execute("SET GLOBAL log_bin_trust_function_creators = 0")
            self.execute(f"DROP USER IF EXISTS {quoted(DEFINER_USER)}")
            self.execute(f"DROP USER IF EXISTS {quoted(READER_USER)}")
            self.execute(f"DROP USER IF EXISTS {quoted(APP_USER)}")

    def drop_program_objects(self):
        """由当前（root）账号清掉 DATABASE 中的存储对象，保留表和数据。"""
        for routine_type, name in self.rows(
            "SELECT ROUTINE_TYPE, ROUTINE_NAME FROM information_schema.ROUTINES "
            "WHERE ROUTINE_SCHEMA=%s", DATABASE,
        ):
            self.execute(f"DROP {routine_type} `{DATABASE}`.`{name}`")
        for name in self.rows(
            "SELECT TRIGGER_NAME FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=%s",
            DATABASE,
        ):
            self.execute(f"DROP TRIGGER `{DATABASE}`.`{name[0]}`")
        for name in self.rows(
            "SELECT TABLE_NAME FROM information_schema.VIEWS WHERE TABLE_SCHEMA=%s",
            DATABASE,
        ):
            self.execute(f"DROP VIEW `{DATABASE}`.`{name[0]}`")

    # ---------- 最小权限应用账号 ----------
    def test_minimal_app_account_can_run_real_workflows_but_not_ddl(self):
        self.drop_user(APP_USER)
        self.install_app()
        self.install_app()  # 可重复执行
        try:
            app = app_connect(APP_USER, APP_PASSWORD, database=DATABASE)
            try:
                cur = app.cursor()
                cur.execute("SHOW GRANTS")
                grants = "\n".join(row[0] for row in cur.fetchall())
                self.assertNotRegex(grants, r"ALL PRIVILEGES")
                self.assertNotRegex(grants, r"GRANT OPTION")
                for forbidden in ("CREATE", "DROP", "ALTER", "GRANT OPTION", "SUPER", "FILE", "CREATE USER"):
                    self.assertNotRegex(grants, rf"(?i)\b{forbidden}\b", grants)

                # DDL 必须被拒绝
                cur.execute("SELECT COUNT(*) FROM book")
                cur.fetchall()
                with self.assertRaises(pymysql.err.MySQLError) as caught:
                    cur.execute("CREATE TABLE should_not_exist(id INT)")
                self.assertIn(caught.exception.args[0], (1044, 1142))
                with self.assertRaises(pymysql.err.MySQLError):
                    cur.execute("SET GLOBAL max_connections=1000")

                # 所有视图可读
                for view in sorted(self.view_names()):
                    cur.execute(f"SELECT * FROM `{view}`")
                    cur.fetchall()

                # 例程可调用：p_borrow_transaction（调用方事务）+ 函数
                cur.execute("START TRANSACTION")
                cur.execute("CALL p_borrow_transaction(2, 1, @msg)")
                cur.execute("SELECT @msg")
                msg = cur.fetchone()[0]
                self.assertTrue(msg.startswith("借阅成功"), msg)
                cur.execute("COMMIT")
                cur.execute("SELECT f_calc_deposit(1)")
                self.assertEqual(cur.fetchone()[0], Decimal("89.70"))
                cur.execute("SELECT f_calc_fine('2026-11-01','2026-12-02')")
                self.assertEqual(cur.fetchone()[0], Decimal("0.50"))

                # DML：还书、遗失、改价审计、取消预约
                cur.execute("SELECT borrow_id FROM book_borrow WHERE user_id=2 AND book_id=1 AND borrow_status=0")
                borrow_id = cur.fetchone()[0]
                cur.execute("INSERT INTO book_return(borrow_id, return_date, operator) VALUES(%s, CURDATE(), 'app')", (borrow_id,))
                cur.execute("SELECT borrow_status FROM book_borrow WHERE borrow_id=%s", (borrow_id,))
                self.assertEqual(cur.fetchone()[0], 1)
                cur.execute("INSERT INTO book_lose(borrow_id, lose_date, compensate) VALUES(7, CURDATE(), 10.00)")
                cur.execute("SELECT borrow_status FROM book_borrow WHERE borrow_id=7")
                self.assertEqual(cur.fetchone()[0], 2)
                cur.execute("UPDATE book SET price=price+1.00 WHERE book_id=1")
                cur.execute("SELECT COUNT(*) FROM price_log WHERE book_id=1")
                self.assertEqual(cur.fetchone()[0], 1)
                cur.execute("UPDATE book_appoint SET appoint_status=2 WHERE appoint_id=3")
                cur.execute("SELECT appoint_status FROM book_appoint WHERE appoint_id=3")
                self.assertEqual(cur.fetchone()[0], 2)
            finally:
                app.close()
        finally:
            self.execute(f"DROP USER IF EXISTS {quoted(APP_USER)}")

    # ---------- 用户敏感列与角色装饰列 ----------
    def test_pii_and_decorative_permission_columns_are_removed(self):
        user_columns = {
            r[0] for r in self.rows(
                "SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=%s AND TABLE_NAME='user'",
                DATABASE,
            )
        }
        self.assertTrue({"password", "id_card", "phone"}.isdisjoint(user_columns))
        role_columns = {
            r[0] for r in self.rows(
                "SELECT COLUMN_NAME FROM information_schema.COLUMNS WHERE TABLE_SCHEMA=%s AND TABLE_NAME='role'",
                DATABASE,
            )
        }
        self.assertEqual(role_columns, {"role_id", "role_name"})
        self.assertEqual(self.rows("SELECT * FROM v_user_safe_info"), [
            (1, "小刚", "xiaogang", "行政部", "普通用户", self.rows("SELECT create_time FROM user WHERE user_id=1")[0][0]),
            (2, "小影", "xiaoying", "行政部", "普通用户", self.rows("SELECT create_time FROM user WHERE user_id=2")[0][0]),
            (3, "大梅", "damei", "后勤部", "图书管理员", self.rows("SELECT create_time FROM user WHERE user_id=3")[0][0]),
            (4, "admin", "admin", "运维部", "系统管理员", self.rows("SELECT create_time FROM user WHERE user_id=4")[0][0]),
        ])

    # ---------- 同人同书唯一活跃借阅 ----------
    def test_one_active_borrow_per_user_and_book_allows_reborrow_after_return(self):
        self.assertEqual(self.one(
            "SELECT COUNT(*) FROM (SELECT user_id, book_id FROM book_borrow "
            "WHERE borrow_status IN (0,2) GROUP BY user_id, book_id HAVING COUNT(*) > 1) d"
        ), 0)
        self.assert_rejected(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
            "VALUES(1,3,CURDATE(),DATE_ADD(CURDATE(), INTERVAL 30 DAY))",
            contains=None,
        )
        # 遗失（仍在占用名额）也阻止同一用户再借同一本书
        self.assert_rejected(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
            "VALUES(2,3,CURDATE(),DATE_ADD(CURDATE(), INTERVAL 30 DAY))",
        )
        # 归还后可重借；历史行保留
        self.execute("INSERT INTO book_return(borrow_id, return_date, operator) VALUES(6, CURDATE(), '回归')")
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow WHERE user_id=1 AND book_id=3"), 1)
        self.execute(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date,remark) "
            "VALUES(1,3,CURDATE(),DATE_ADD(CURDATE(), INTERVAL 30 DAY),'重借')"
        )
        self.assertEqual(self.one(
            "SELECT COUNT(*) FROM book_borrow WHERE user_id=1 AND book_id=3 AND remark='重借'"), 1)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow WHERE user_id=1 AND book_id=3"), 2)
        self.assert_inventory_consistent()

    # ---------- 30 天借期约束 ----------
    def test_insert_borrow_enforces_exactly_30_day_term(self):
        bad = [
            ("INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
             "VALUES(4,3,'2026-12-01','2026-12-30')"),
            ("INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
             "VALUES(4,3,'2026-12-01','2027-01-01')"),
            ("INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
             "VALUES(4,3,'2026-12-01','2026-12-01')"),
        ]
        for sql in bad:
            with self.subTest(sql=sql):
                self.assert_rejected(sql, contains="借期必须为30天")
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow WHERE user_id=4 AND book_id=3 AND borrow_status=0"), 0)
        self.execute(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date,remark) "
            "VALUES(4,3,'2026-12-01','2026-12-31','30天回归')"
        )
        self.assertEqual(self.one("SELECT DATEDIFF(due_date,borrow_date) FROM book_borrow WHERE remark='30天回归'"), 30)
        # 过程借出的借期同样满足约束
        message = self.call_borrow(2, 1)
        self.assertTrue(message.startswith("借阅成功"), message)
        # 种子历史也已规范为 30 天借期
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow WHERE DATEDIFF(due_date,borrow_date) <> 30"), 0)
        self.assert_inventory_consistent()

    # ---------- 遗失扣减总量且不下溢 ----------
    def test_loss_decrements_total_keeps_stock_and_never_underflows(self):
        before = self.rows("SELECT total, stock FROM book WHERE book_id=2")[0]
        self.execute("INSERT INTO book_lose(borrow_id, lose_date, compensate) VALUES(8, CURDATE(), 10.00)")
        after = self.rows("SELECT total, stock FROM book WHERE book_id=2")[0]
        self.assertEqual((before[0] - 1, before[1]), after)
        self.assertEqual(self.one("SELECT borrow_status FROM book_borrow WHERE borrow_id=8"), 2)
        self.assert_inventory_consistent()

        # 单本馆藏：借出 → 遗失 → total/stock 都归零而不出现负数
        self.execute(
            "INSERT INTO book(book_id,book_name,author,price,has_cd,classify_id,total,stock,isbn) "
            "VALUES(950,'唯一一本','作者',10.00,0,1,1,1,'T-950')"
        )
        self.execute(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
            "VALUES(3,950,CURDATE(),DATE_ADD(CURDATE(), INTERVAL 30 DAY))"
        )
        self.assertEqual(self.rows("SELECT total, stock FROM book WHERE book_id=950")[0], (1, 0))
        # 先取出借阅号再按值插入：INSERT ... SELECT 会读取 book_borrow，
        # 而 AFTER INSERT 触发器又要更新 book_borrow，MySQL/MariaDB 禁止这种同一语句回写（错误 1442）。
        borrow_id_950 = self.one(
            "SELECT borrow_id FROM book_borrow WHERE book_id=950 AND borrow_status=0")
        self.execute("INSERT INTO book_lose(borrow_id, lose_date, compensate) VALUES(%s, CURDATE(), 10.00)",
                     borrow_id_950)
        self.assertEqual(self.rows("SELECT total, stock FROM book WHERE book_id=950")[0], (0, 0))
        self.assert_inventory_consistent()

        # 数据已不一致（有在借但 total=0）时，遗失登记拒绝而不是让 total 下溢为 -1
        self.execute("UPDATE book SET total=0, stock=0 WHERE book_id=4")
        error = self.assert_rejected("INSERT INTO book_lose(borrow_id, lose_date, compensate) VALUES(7, CURDATE(), 5.00)")
        self.assertIn("馆藏数量不足", str(error))
        self.assertEqual(self.one("SELECT borrow_status FROM book_borrow WHERE borrow_id=7"), 0)
        self.assertEqual(self.rows("SELECT total, stock FROM book WHERE book_id=4")[0], (0, 0))
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_lose"), 5)

    # ---------- 预约表定位与角色列核验 ----------
    def test_appointment_is_experimental_documented_and_has_no_fake_workflow(self):
        triggers = {r[0] for r in self.rows(
            "SELECT TRIGGER_NAME FROM information_schema.TRIGGERS WHERE TRIGGER_SCHEMA=%s", DATABASE)}
        self.assertFalse(any("appoint" in t for t in triggers))
        routines = {r[0] for r in self.rows(
            "SELECT ROUTINE_NAME FROM information_schema.ROUTINES WHERE ROUTINE_SCHEMA=%s", DATABASE)}
        self.assertFalse(any("appoint" in r for r in routines))
        readme = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("实验性", readme)
        for piece in ("不包含", "预约状态机", "不提供"):
            self.assertIn(piece, readme)
        # 唯一约束仍是取值合法性，不做虚假的流转承诺
        self.assert_rejected("INSERT INTO book_appoint(user_id,book_id,appoint_status) VALUES(1,1,3)")

    # ---------- 图书软归档 ----------
    def test_book_archive_is_a_real_soft_delete_path(self):
        self.cur.execute("CALL p_archive_book(2, @archive_msg)")
        self.cur.execute("SELECT @archive_msg")
        message = self.cur.fetchone()[0]
        self.assertIn("仍有未归还借阅", message)
        self.assertEqual(self.one("SELECT is_archived FROM book WHERE book_id=2"), 0)
        self.cur.execute("CALL p_archive_book(999999, @archive_msg)")
        self.cur.execute("SELECT @archive_msg")
        self.assertIn("图书不存在", self.cur.fetchone()[0])

        # 归还后只读视图排除归档图书，借阅历史与行本身保留
        self.execute("INSERT INTO book_return(borrow_id, return_date, operator) VALUES(8, CURDATE(), '归档测试')")
        self.cur.execute("CALL p_archive_book(2, @archive_msg)")
        self.cur.execute("SELECT @archive_msg")
        self.assertEqual(self.cur.fetchone()[0], "归档成功（book_id=2）")
        self.assertEqual(self.one("SELECT is_archived FROM book WHERE book_id=2"), 1)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book WHERE book_id=2"), 1)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow WHERE book_id=2"), 5)
        self.assertEqual(self.one("SELECT COUNT(*) FROM v_book_hot WHERE book_id=2"), 0)
        self.assertEqual(
            self.rows("SELECT book_kinds, total_qty, assets_amount FROM v_classify_assets WHERE classify_id=3"),
            [(1, Decimal("999"), Decimal("59680.40"))],
        )
        sets = self.call_sets("p_generate_report")
        report = "\n".join(str(cell) for rows in sets for row in rows for cell in row)
        self.assertIn("分类：T 工业技术 | 种类数：1 | 总资产：￥59,680.40", report)
        self.assert_rejected(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
            "VALUES(1,2,CURDATE(),DATE_ADD(CURDATE(), INTERVAL 30 DAY))",
            contains="已归档",
        )
        message = self.call_borrow(1, 2)
        self.assertIn("已归档", message)
        # 显式恢复后可再次借阅（软删除可逆）
        self.execute("UPDATE book SET is_archived=0 WHERE book_id=2")
        message = self.call_borrow(1, 2)
        self.assertTrue(message.startswith("借阅成功"), message)
        self.assert_inventory_consistent()

    # ---------- 分类资产不重复求和 ----------
    def test_classification_assets_count_each_book_once_without_parent_child_double_sum(self):
        self.execute("INSERT INTO book_classify(classify_id,classify_name,parent_id) VALUES(30,'TP 自动化',3)")
        self.execute(
            "INSERT INTO book(book_id,book_name,author,price,has_cd,classify_id,total,stock,isbn) "
            "VALUES(930,'子分类图书','作者',100.00,0,30,2,2,'T-930')"
        )
        assets = dict(self.rows(
            "SELECT classify_id, assets_amount FROM v_classify_assets ORDER BY classify_id"))
        # 父分类 3 只统计直属图书（book1 998 本 + book2 1998 本），不把子分类 30 加进来
        self.assertEqual(assets[3], Decimal("219120.80"))
        self.assertEqual(assets[30], Decimal("200.00"))
        total_global = self.one("SELECT SUM(price * stock) FROM book WHERE is_archived=0")
        self.assertEqual(sum(assets.values()), total_global)
        self.assertEqual(self.rows(
            "SELECT book_kinds, total_qty FROM v_classify_assets WHERE classify_id=30"), [(1, Decimal("2"))])

        # 存储过程报告采用同一口径：父分类行仍是 219,120.80，子分类行有 200.00
        sets = self.call_sets("p_generate_report")
        text = "\n".join(str(cell) for rows in sets for row in rows for cell in row)
        self.assertIn("分类：T 工业技术 | 种类数：2 | 总资产：￥219,120.80", text)
        self.assertIn("分类：TP 自动化 | 种类数：1 | 总资产：￥200.00", text)
        self.assertNotIn("分类：T 工业技术 | 种类数：3", text)
        self.assertEqual(self.one(
            "SELECT COUNT(*) FROM book_borrow WHERE book_id=930"), 0)

    # ---------- 逾期口径唯一 ----------
    def test_overdue_definition_is_due_date_based_not_a_second_30_day_threshold(self):
        for book_id, borrow_offset, remark in ((940, 60, "逾期30天"), (941, 31, "逾期1天"), (942, 30, "今日到期")):
            self.execute(
                "INSERT INTO book(book_id,book_name,author,price,has_cd,classify_id,total,stock,isbn) "
                "VALUES(%s,%s,'作者',10.00,0,1,1,1,%s)",
                book_id, remark, f"T-{book_id}",
            )
            self.execute(
                "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date,remark) "
                "VALUES(1,%s,DATE_SUB(CURDATE(), INTERVAL %s DAY),DATE_SUB(CURDATE(), INTERVAL %s DAY),%s)",
                book_id, borrow_offset, borrow_offset - 30, remark,
            )
        view = {r[0]: r[1] for r in self.rows(
            "SELECT bb.book_id, v.overdue_days FROM v_overdue_records v "
            "JOIN book_borrow bb ON bb.borrow_id = v.borrow_id "
            "WHERE bb.book_id IN (940,941,942)")}
        self.assertEqual(view.get(940), 30)
        self.assertEqual(view.get(941), 1)
        self.assertNotIn(942, view)

    # ---------- Top3 并列密集排名 ----------
    def test_top_reader_uses_dense_rank_and_keeps_all_ties(self):
        rows = self.rows(
            "SELECT user_id, borrow_count, rank_no FROM v_top_reader ORDER BY rank_no, user_id")
        self.assertEqual(rows, [(2, 5, 1), (1, 4, 2), (3, 4, 2), (4, 4, 2)])
        sets = self.call_sets("p_top_reader_report")
        text = "\n".join(str(cell) for rows in sets for row in rows for cell in row)
        self.assertEqual(text.count("第2名"), 3)
        self.assertIn("小刚", text)
        self.assertIn("大梅", text)
        self.assertIn("admin", text)
        self.assertNotIn("第3名", text)

    # ---------- 演示视图移除 ----------
    def test_demo_view_is_removed(self):
        self.assertEqual(self.view_names(), {
            "user_info_view", "user_book_borrow_view", "user_book_return_view",
            "v_user_safe_info", "v_borrow_info", "v_overdue_records",
            "v_user_borrow_stats", "v_book_hot", "v_top_reader", "v_classify_assets",
        })
        self.assert_rejected("SELECT * FROM v_demo_temp")
        schema = (ROOT / "docs" / "schema.md").read_text(encoding="utf-8")
        self.assertNotIn("v_demo_temp", schema)

    # ---------- 可移植入口与重置护栏 ----------
    def test_portable_entrypoints_and_real_reset_guard(self):
        for path in (INIT_SQL, RESET_SQL):
            text = path.read_text(encoding="utf-8")
            executable = re.sub(r"/\*.*?\*/", "", text, flags=re.S)
            executable = re.sub(r"--[^\n]*", "", executable)
            executable = re.sub(r"^\s*#[^\n]*", "", executable, flags=re.M)
            with self.subTest(path=path.name):
                self.assertNotRegex(executable, r"(?i)\bSOURCE\b")
                self.assertNotRegex(executable, r"(?i)\bDROP\s+DATABASE\b")
        # reset.sql 被直接喂给客户端也不会删库
        self.execute("INSERT INTO dept(dept_id,dept_name,remark) VALUES(960,'护栏测试','keep')")
        result = subprocess.run(
            [MYSQL_BIN, "--protocol=TCP", f"--host={HOST}", f"--port={PORT}",
             f"--user={USER}", "--default-character-set=utf8mb4"],
            input=RESET_SQL.read_bytes(), env=runner_env(), cwd=str(ROOT),
            capture_output=True, timeout=60,
        )
        self.assertEqual(result.returncode, 0, result.stderr.decode("utf-8", "replace"))
        self.assertEqual(self.one("SELECT COUNT(*) FROM dept WHERE dept_id=960"), 1)

        # 未显式确认时 runner 拒绝销毁，数据保持不变
        result = run_runner("reset")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("reset-local-books", result.stdout + result.stderr)
        self.assertEqual(self.one("SELECT COUNT(*) FROM dept WHERE dept_id=960"), 1)

        # 显式确认后才允许重建本地课程库
        result = run_runner("reset", "--reset-local-books")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.one("SELECT COUNT(*) FROM dept WHERE dept_id=960"), 0)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow"), 17)
        self.assertIn("初始化完成", result.stdout)

        # init 可移植且保留已有数据
        self.execute("INSERT INTO dept(dept_id,dept_name,remark) VALUES(961,'init测试','keep')")
        result = run_runner("init")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.one("SELECT COUNT(*) FROM dept WHERE dept_id=961"), 1)

        # reset 不允许指向非本机地址（在参数解析/连接前就拒绝）
        env = runner_env(extra={"MYSQL_HOST": "192.0.2.10"})
        result = subprocess.run(
            [sys.executable, str(RUNNER), "reset", "--reset-local-books"],
            cwd=str(ROOT), env=env, capture_output=True, text=True,
            encoding="utf-8", errors="replace", timeout=30,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("本机", result.stdout + result.stderr)

    # ---------- SQL 模式 ----------
    def test_sql_mode_is_explicit_and_enforces_only_full_group_by_and_strict(self):
        mode = self.one("SELECT @@SESSION.sql_mode")
        for flag in SQL_MODE.split(","):
            with self.subTest(flag=flag):
                self.assertIn(flag, mode.split(","))
        self.assert_rejected("SELECT dept_id, user_name, COUNT(*) FROM user GROUP BY dept_id")

    # ---------- 文档与实现一致性 ----------
    def test_readme_changelog_docs_match_final_contract_and_have_no_internal_ids(self):
        texts = {
            name: (ROOT / name).read_text(encoding="utf-8")
            for name in ("README.md", "CHANGELOG.md", "docs/schema.md")
        }
        for name, text in texts.items():
            with self.subTest(doc=name):
                self.assertNotRegex(text, r"\b(?:P0-\d+|S-\d+|D-\d+|E-\d+|P-\d+)\b")
                self.assertNotRegex(text, r"(?i)deepseek|claude|codex|chatgpt|作为\s*AI|AI\s*生成")
        self.assertNotIn("id_card", texts["README.md"])
        self.assertNotIn("`phone`", texts["README.md"])
        self.assertNotIn("`permission`", texts["README.md"])
        self.assertIn("v_demo_temp", texts["CHANGELOG.md"])  # 变更记录里说明已移除
        self.assertIn("SQL SECURITY INVOKER", texts["README.md"])
        self.assertIn("install_app_user.py", texts["README.md"])
        self.assertIn("db_runner.py", texts["README.md"])
        for name, text in texts.items():
            if name == "CHANGELOG.md":
                continue
            with self.subTest(doc=name, stale="v_demo_temp"):
                self.assertNotIn("v_demo_temp", text)


if __name__ == "__main__":
    unittest.main(verbosity=2)
