"""数据库集成测试：每次用例都重建 books 库，不依赖任何已有数据。

先安装 PyMySQL 并准备一个可连接的 MySQL/MariaDB，再运行：
    python -m unittest discover -s tests -v

连接参数从环境变量读取：MYSQL_HOST、MYSQL_PORT、MYSQL_USER、MYSQL_PWD、MYSQL_BIN。
MYSQL_BIN 可指向 mysql 或 mariadb 命令行客户端。
"""

from __future__ import annotations

import os
import shutil
import subprocess
import threading
import unittest
from decimal import Decimal
from pathlib import Path

import pymysql
import pymysql.err

ROOT = Path(__file__).resolve().parents[1]
SQL_FILE = ROOT / "sql" / "books.sql"
HOST = os.getenv("MYSQL_HOST", "127.0.0.1")
PORT = int(os.getenv("MYSQL_PORT", "3306"))
USER = os.getenv("MYSQL_USER", "root")
PASSWORD = os.getenv("MYSQL_PWD", "")
MYSQL_BIN = os.getenv("MYSQL_BIN", "mysql")
DATABASE = "books"


def bootstrap() -> None:
    """用命令行客户端执行整份初始化脚本；失败时保留真实 stderr。"""
    env = os.environ.copy()
    if PASSWORD:
        env["MYSQL_PWD"] = PASSWORD
    cmd = [
        MYSQL_BIN,
        "--protocol=TCP",
        f"--host={HOST}",
        f"--port={PORT}",
        f"--user={USER}",
        "--default-character-set=utf8mb4",
    ]
    with SQL_FILE.open("rb") as stdin:
        result = subprocess.run(cmd, stdin=stdin, env=env, capture_output=True, timeout=90)
    if result.returncode:
        raise RuntimeError(
            "sql/books.sql 导入失败：\n"
            + result.stderr.decode("utf-8", errors="replace")
            + result.stdout.decode("utf-8", errors="replace")
        )


def connect():
    return pymysql.connect(
        host=HOST,
        port=PORT,
        user=USER,
        password=PASSWORD,
        database=DATABASE,
        charset="utf8mb4",
        autocommit=True,
    )


class DatabaseTestCase(unittest.TestCase):
    reset_each = True

    @classmethod
    def setUpClass(cls):
        if not shutil.which(MYSQL_BIN) and not Path(MYSQL_BIN).exists():
            raise unittest.SkipTest(f"找不到 MySQL 客户端：{MYSQL_BIN}")
        if not cls.reset_each:
            bootstrap()

    def setUp(self):
        if self.reset_each:
            bootstrap()
        self.db = connect()
        self.cur = self.db.cursor()

    def tearDown(self):
        self.cur.close()
        self.db.close()

    def rows(self, sql, *args):
        self.cur.execute(sql, args or None)
        return [tuple(row) for row in self.cur.fetchall()]

    def one(self, sql, *args):
        rows = self.rows(sql, *args)
        self.assertTrue(rows, f"查询没有返回行：{sql}")
        return rows[0][0]

    def execute(self, sql, *args):
        return self.cur.execute(sql, args or None)

    def call_borrow(self, user_id, book_id):
        self.cur.execute("CALL p_borrow_transaction(%s, %s, @msg)", (user_id, book_id))
        self.cur.execute("SELECT @msg")
        return self.cur.fetchone()[0]

    def assert_rejected(self, sql, *args, contains=None):
        with self.assertRaises(pymysql.err.MySQLError) as caught:
            self.execute(sql, *args)
        if contains is not None:
            self.assertIn(contains, str(caught.exception))
        return caught.exception

    def call_sets(self, name):
        """取回过程的全部结果集，忽略没有行集的空结果。"""
        self.cur.execute(f"CALL `{name}`()")
        collected = []
        while True:
            if self.cur.description is not None:
                collected.append(self.cur.fetchall())
            if not self.cur.nextset():
                break
        return collected


class SchemaTests(DatabaseTestCase):
    reset_each = False

    def test_base_tables_are_exactly_the_ten_designed_tables(self):
        actual = {
            r[0]
            for r in self.rows(
                """SELECT TABLE_NAME FROM information_schema.TABLES
                   WHERE TABLE_SCHEMA=%s AND TABLE_TYPE='BASE TABLE'""",
                DATABASE,
            )
        }
        expected = {
            "dept", "role", "user", "book_classify", "book",
            "book_borrow", "book_return", "book_appoint", "book_lose", "price_log",
        }
        self.assertEqual(actual, expected)

    def test_all_views_exist(self):
        actual = {
            r[0]
            for r in self.rows(
                "SELECT TABLE_NAME FROM information_schema.VIEWS WHERE TABLE_SCHEMA=%s",
                DATABASE,
            )
        }
        expected = {
            "user_info_view", "user_book_borrow_view", "user_book_return_view",
            "v_user_safe_info", "v_borrow_info", "v_overdue_records",
            "v_user_borrow_stats", "v_book_hot", "v_top_reader",
            "v_classify_assets", "v_demo_temp",
        }
        self.assertEqual(actual, expected)

    def test_functions_procedures_and_triggers_exist(self):
        routines = dict(self.rows(
            """SELECT ROUTINE_NAME, ROUTINE_TYPE FROM information_schema.ROUTINES
               WHERE ROUTINE_SCHEMA=%s""",
            DATABASE,
        ))
        self.assertEqual(
            {n for n, t in routines.items() if t == "FUNCTION"},
            {"f_calc_fine", "f_calc_deposit", "f_get_borrow_count", "f_is_overdue"},
        )
        self.assertEqual(
            {n for n, t in routines.items() if t == "PROCEDURE"},
            {"p_generate_report", "p_top_reader_report", "p_overdue_users",
             "p_book_lose_report", "p_borrow_transaction"},
        )
        triggers = {
            r[0]
            for r in self.rows(
                """SELECT TRIGGER_NAME FROM information_schema.TRIGGERS
                   WHERE TRIGGER_SCHEMA=%s""",
                DATABASE,
            )
        }
        self.assertEqual(
            triggers,
            {"trg_auto_return", "trg_auto_lose", "trg_update_price_log",
             "trg_before_borrow_check", "trg_before_return_check", "trg_before_lose_check",
             "trg_auto_borrow"},
        )

    def test_foreign_keys_and_check_constraints(self):
        fks = {
            r[0]
            for r in self.rows(
                """SELECT CONSTRAINT_NAME FROM information_schema.TABLE_CONSTRAINTS
                   WHERE CONSTRAINT_SCHEMA=%s AND CONSTRAINT_TYPE='FOREIGN KEY'""",
                DATABASE,
            )
        }
        self.assertEqual(len(fks), 9)
        checks = {
            r[0]
            for r in self.rows(
                """SELECT CONSTRAINT_NAME FROM information_schema.TABLE_CONSTRAINTS
                   WHERE CONSTRAINT_SCHEMA=%s AND CONSTRAINT_TYPE='CHECK'""",
                DATABASE,
            )
        }
        self.assertEqual(
            checks,
            {"chk_book_price", "chk_book_stock", "chk_book_cd", "chk_user_gender",
             "chk_borrow_dates", "chk_appoint_status", "chk_lose_compensate",
             "chk_borrow_status"},
        )


class SeedDataTests(DatabaseTestCase):
    reset_each = False

    def test_row_counts(self):
        expected = {
            "dept": 3, "role": 3, "user": 4, "book_classify": 3, "book": 4,
            "book_borrow": 17, "book_return": 10, "book_appoint": 6,
            "book_lose": 3, "price_log": 0,
        }
        for table, count in expected.items():
            with self.subTest(table=table):
                self.assertEqual(self.one(f"SELECT COUNT(*) FROM `{table}`"), count)

    def test_stock_matches_total_minus_unreturned_or_lost(self):
        rows = self.rows(
            """SELECT k.book_id, k.total, k.stock,
                      COALESCE(SUM(b.borrow_status IN (0, 2)), 0) AS out_qty
               FROM book k LEFT JOIN book_borrow b ON b.book_id = k.book_id
               GROUP BY k.book_id, k.total, k.stock ORDER BY k.book_id"""
        )
        self.assertEqual(len(rows), 4)
        for book_id, total, stock, out_qty in rows:
            with self.subTest(book_id=book_id):
                self.assertEqual(total - stock, int(out_qty))
        self.assertEqual([(r[0], r[2]) for r in rows], [(1, 998), (2, 1998), (3, 498), (4, 499)])

    def test_returned_and_lost_records_are_consistent(self):
        self.assertEqual(self.one(
            "SELECT COUNT(*) FROM book_return r JOIN book_borrow b ON b.borrow_id=r.borrow_id "
            "WHERE b.borrow_status <> 1 OR r.return_date < b.borrow_date"
        ), 0)
        self.assertEqual(self.one(
            "SELECT COUNT(*) FROM book_lose l JOIN book_borrow b ON b.borrow_id=l.borrow_id "
            "WHERE b.borrow_status <> 2 OR l.lose_date < b.borrow_date"
        ), 0)
        self.assertEqual(self.one(
            "SELECT COUNT(*) FROM book_borrow WHERE DATE(due_date) < DATE(borrow_date)"
        ), 0)

    def test_demo_passwords_are_bcrypt_hashes_not_plaintext(self):
        rows = self.rows("SELECT login_name, password FROM user ORDER BY user_id")
        for login_name, password in rows:
            with self.subTest(login=login_name):
                self.assertNotEqual(password, "123456")
                self.assertRegex(password, r"^\$2[aby]\$\d{2}\$[./A-Za-z0-9]{53}$")
                self.assertEqual(len(password), 60)


class CheckConstraintTests(DatabaseTestCase):
    reset_each = False

    def test_user_gender_rejects_unknown_value_but_accepts_null_and_examples(self):
        self.assertEqual(self.one("SELECT COUNT(*) FROM user WHERE gender IS NULL"), 0)
        self.assert_rejected(
            "INSERT INTO user(user_name,login_name,password,gender,role_id) "
            "VALUES('测试','test_gender','x','未知',1)",
        )
        self.assertEqual(self.one("SELECT COUNT(*) FROM user WHERE login_name='test_gender'"), 0)

    def test_book_price_stock_and_cd_constraints(self):
        cases = [
            ("INSERT INTO book(book_id,book_name,author,price,has_cd,classify_id,total,stock,isbn) "
             "VALUES(91,'测试','作者',-0.01,0,1,1,1,'TEST-91')",),
            ("INSERT INTO book(book_id,book_name,author,price,has_cd,classify_id,total,stock,isbn) "
             "VALUES(93,'测试','作者',10.00,2,1,1,1,'TEST-93')",),
            ("UPDATE book SET stock=-1 WHERE book_id=1",),
            ("UPDATE book SET stock=total+1 WHERE book_id=1",),
            ("UPDATE book SET has_cd=3 WHERE book_id=1",),
        ]
        for (sql,) in cases:
            with self.subTest(sql=sql):
                self.assert_rejected(sql)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book WHERE book_id>=91"), 0)

    def test_borrow_status_and_date_order_constraints(self):
        bad = [
            ("INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date,borrow_status) "
             "VALUES(1,1,'2026-12-01','2026-12-31',3)"),
            ("INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date,borrow_status) "
             "VALUES(1,1,'2026-12-31','2026-12-01',0)"),
        ]
        for sql in bad:
            with self.subTest(sql=sql):
                self.assert_rejected(sql)

    def test_appointment_status_constraint(self):
        self.assert_rejected(
            "INSERT INTO book_appoint(user_id,book_id,appoint_status) VALUES(1,1,3)"
        )

    def test_loss_compensation_cannot_be_negative(self):
        # 用已有未还的借阅 8 验证：负赔偿额被 CHECK 拒绝，触发器也不会留下半条记录。
        self.assert_rejected(
            "INSERT INTO book_lose(borrow_id,lose_date,compensate) "
            "VALUES(8,'2026-12-20',-1)",
        )
        self.assertEqual(self.one("SELECT borrow_status FROM book_borrow WHERE borrow_id=8"), 0)


class FunctionTests(DatabaseTestCase):
    reset_each = False

    def test_fine_boundaries(self):
        # (借出日, 归还日)：借期30天，逾期天数 = DATEDIFF - 30。
        cases = [
            ("2026-11-01", "2026-11-25", Decimal("0.00")),  # 提前还
            ("2026-11-01", "2026-12-01", Decimal("0.00")),  # 恰好第30天
            ("2026-11-01", "2026-12-02", Decimal("0.50")),  # 逾期1天
            ("2026-11-01", "2026-12-11", Decimal("5.00")),  # 逾期10天
            ("2026-11-01", "2026-12-12", Decimal("6.00")),  # 逾期11天
            ("2026-11-01", "2026-12-31", Decimal("25.00")), # 逾期30天
            ("2026-11-01", "2027-01-01", Decimal("27.00")), # 逾期31天
        ]
        for borrow_date, return_date, fine in cases:
            with self.subTest(overdue=return_date):
                actual = self.one("SELECT f_calc_fine(%s,%s)", borrow_date, return_date)
                self.assertEqual(actual, fine)

    def test_fine_without_return_date_uses_current_date(self):
        a = self.one("SELECT f_calc_fine('2026-10-20', NULL)")
        b = self.one("SELECT f_calc_fine('2026-10-20', CURDATE())")
        self.assertEqual(a, b)

    def test_deposit(self):
        self.assertEqual(self.one("SELECT f_calc_deposit(1)"), Decimal("89.70"))
        self.assertEqual(self.one("SELECT f_calc_deposit(4)"), Decimal("74.85"))
        self.assertEqual(self.one("SELECT f_calc_deposit(999999)"), Decimal("0.00"))

    def test_borrow_counts(self):
        self.assertEqual(
            [self.one("SELECT f_get_borrow_count(%s)", uid) for uid in (1, 2, 3, 4, 999)],
            [4, 5, 4, 4, 0],
        )

    def test_overdue_days_matches_current_status(self):
        # 借阅6属于未归还且已到期；借阅1已归还，即使日期早也不应算逾期。
        expected = self.one("SELECT GREATEST(DATEDIFF(CURDATE(), due_date), 0) FROM book_borrow WHERE borrow_id=6")
        self.assertEqual(self.one("SELECT f_is_overdue(6)"), expected)
        self.assertEqual(self.one("SELECT f_is_overdue(1)"), 0)
        self.assertEqual(self.one("SELECT f_is_overdue(999999)"), 0)


class ViewTests(DatabaseTestCase):
    reset_each = False

    def test_top_reader_ranking(self):
        rows = self.rows("SELECT user_id,user_name,borrow_count FROM v_top_reader ORDER BY borrow_count DESC")
        self.assertEqual(rows, [(2, "小影", 5), (1, "小刚", 4), (3, "大梅", 4)])

    def test_borrow_stats_keeps_users_with_zero(self):
        # 给统计视图增加用户不必要；先确认四位种子用户与借阅表逐人计数一致。
        expected = dict(self.rows(
            "SELECT user_id,COUNT(*) FROM book_borrow GROUP BY user_id"
        ))
        actual = dict(self.rows("SELECT user_id,borrow_count FROM v_user_borrow_stats"))
        for uid in (1, 2, 3, 4):
            self.assertEqual(actual[uid], expected.get(uid, 0))

    def test_book_hot_counts_and_zero_borrowed_books(self):
        rows = self.rows("SELECT book_id,borrow_times FROM v_book_hot ORDER BY book_id")
        self.assertEqual(rows, [(1, 4), (2, 5), (3, 4), (4, 4)])
        # 新书未借出时计数应为 0，而不是从视图消失。
        try:
            self.execute(
                "INSERT INTO book(book_id,book_name,author,price,has_cd,classify_id,total,stock,isbn) "
                "VALUES(88,'零借阅测试','作者',12.00,0,1,1,1,'TEST-88')"
            )
            self.assertEqual(self.one("SELECT borrow_times FROM v_book_hot WHERE book_id=88"), 0)
        finally:
            self.execute("DELETE FROM book WHERE book_id=88")

    def test_classification_assets(self):
        rows = self.rows(
            "SELECT classify_id,classify_name,book_kinds,total_qty,assets_amount "
            "FROM v_classify_assets ORDER BY classify_id"
        )
        self.assertEqual(
            rows,
            [
                (1, "E 军事", 1, Decimal("500"), Decimal("38246.40")),
                (2, "F 经济", 1, Decimal("500"), Decimal("24900.10")),
                (3, "T 工业技术", 2, Decimal("3000"), Decimal("219120.80")),
            ],
        )

    def test_safe_views_do_not_expose_password_or_id_card(self):
        for view in ("v_user_safe_info", "user_info_view"):
            columns = {
                r[0]
                for r in self.rows(
                    "SELECT COLUMN_NAME FROM information_schema.COLUMNS "
                    "WHERE TABLE_SCHEMA=%s AND TABLE_NAME=%s",
                    DATABASE, view,
                )
            }
            self.assertTrue({"user_id", "user_name", "login_name"} <= columns)
            self.assertTrue({"password", "id_card"}.isdisjoint(columns))
            self.assertEqual(len(self.rows(f"SELECT * FROM `{view}`")), 4)

    def test_join_views_return_expected_shapes(self):
        self.assertEqual(len(self.rows("SELECT * FROM user_book_borrow_view")), 17)
        self.assertEqual(len(self.rows("SELECT * FROM user_book_return_view")), 10)
        borrow_cols = [
            r[0] for r in self.rows(
                "SELECT COLUMN_NAME FROM information_schema.COLUMNS "
                "WHERE TABLE_SCHEMA=%s AND TABLE_NAME='user_book_borrow_view'", DATABASE,
            )
        ]
        self.assertEqual(
            borrow_cols,
            ["user_id", "login_name", "user_name", "book_name", "publisher", "borrow_date", "return_date"],
        )
        status_map = dict(self.rows("SELECT borrow_status, COUNT(*) FROM book_borrow GROUP BY borrow_status"))
        self.assertEqual(status_map, {0: 4, 1: 10, 2: 3})
        self.assertEqual(len(self.rows("SELECT * FROM v_borrow_info")), 17)
        self.assertTrue(all(len(r) == 6 for r in self.rows("SELECT * FROM v_borrow_info")))


class TriggerAndProcedureTests(DatabaseTestCase):
    def test_direct_borrow_insert_decrements_stock(self):
        self.execute(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date,remark) "
            "VALUES(1,1,'2026-12-30','2027-01-29','自动扣减测试')"
        )
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=1"), 997)
        self.assertEqual(self.one(
            "SELECT borrow_status FROM book_borrow WHERE remark='自动扣减测试'"), 0)

    def test_borrow_rejected_when_stock_is_zero(self):
        self.execute("UPDATE book SET stock=0 WHERE book_id=3")
        before = self.one("SELECT COUNT(*) FROM book_borrow")
        error = self.assert_rejected(
            "INSERT INTO book_borrow(user_id,book_id,borrow_date,due_date) "
            "VALUES(1,3,CURDATE(),DATE_ADD(CURDATE(), INTERVAL 30 DAY))"
        )
        self.assertIn("库存不足", str(error))
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow"), before)
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=3"), 0)

    def test_return_updates_status_and_restores_stock(self):
        self.execute(
            "INSERT INTO book_return(borrow_id,return_date,operator,remark) "
            "VALUES(8,'2026-12-20','测试员','正常归还')"
        )
        self.assertEqual(self.one("SELECT borrow_status FROM book_borrow WHERE borrow_id=8"), 1)
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=2"), 1999)

    def test_return_rejects_missing_lost_already_returned_and_early_dates(self):
        cases = [
            (999999, "2026-12-20", "借阅记录不存在"),
            (3, "2026-12-20", "已归还或已登记遗失"),
            (1, "2026-12-20", "已归还或已登记遗失"),
            (8, "2026-12-04", "归还日期早于借阅日期"),
        ]
        for borrow_id, return_date, message in cases:
            with self.subTest(borrow_id=borrow_id, return_date=return_date):
                before = self.one("SELECT stock FROM book WHERE book_id=2")
                error = self.assert_rejected(
                    "INSERT INTO book_return(borrow_id,return_date) VALUES(%s,%s)",
                    borrow_id, return_date,
                )
                self.assertIn(message, str(error))
                self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=2"), before)
        self.assertEqual(self.one("SELECT borrow_status FROM book_borrow WHERE borrow_id=8"), 0)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_return"), 10)

    def test_lose_updates_status_without_restoring_stock(self):
        self.execute(
            "INSERT INTO book_lose(borrow_id,lose_date,compensate,remark) "
            "VALUES(8,'2026-12-20',159.60,'测试遗失')"
        )
        self.assertEqual(self.one("SELECT borrow_status FROM book_borrow WHERE borrow_id=8"), 2)
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=2"), 1998)

    def test_lose_rejects_missing_lost_returned_and_early_dates(self):
        cases = [
            (999999, "2026-12-20", "借阅记录不存在"),
            (3, "2026-12-20", "已归还或已登记遗失"),
            (1, "2026-12-20", "已归还或已登记遗失"),
            (8, "2026-12-04", "遗失日期早于借阅日期"),
        ]
        for borrow_id, lose_date, message in cases:
            with self.subTest(borrow_id=borrow_id, lose_date=lose_date):
                before = self.one("SELECT stock FROM book WHERE book_id=2")
                error = self.assert_rejected(
                    "INSERT INTO book_lose(borrow_id,lose_date,compensate) "
                    "VALUES(%s,%s,10.00)",
                    borrow_id, lose_date,
                )
                self.assertIn(message, str(error))
                self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=2"), before)
        self.assertEqual(self.one("SELECT borrow_status FROM book_borrow WHERE borrow_id=8"), 0)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_lose"), 3)

    def test_price_update_is_audited(self):
        self.execute("UPDATE book SET price=65.00 WHERE book_id=1")
        rows = self.rows("SELECT book_id,old_price,new_price FROM price_log ORDER BY log_id")
        self.assertEqual(rows, [(1, Decimal("59.80"), Decimal("65.00"))])
        self.execute("UPDATE book SET price=65.00 WHERE book_id=1")
        self.assertEqual(self.one("SELECT COUNT(*) FROM price_log"), 1)
        self.execute("UPDATE book SET price=70.00 WHERE book_id=1")
        self.assertEqual(self.one("SELECT COUNT(*) FROM price_log"), 2)

    def test_borrow_procedure_success_commits_and_reflects_stock(self):
        before = self.one("SELECT COUNT(*) FROM book_borrow")
        message = self.call_borrow(1, 1)
        self.assertIn("借阅成功", message)
        self.assertIn("剩余库存=997", message)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow"), before + 1)
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=1"), 997)
        row = self.rows(
            "SELECT user_id,book_id,borrow_status,DATEDIFF(due_date,borrow_date) "
            "FROM book_borrow ORDER BY borrow_id DESC LIMIT 1"
        )[0]
        self.assertEqual(row, (1, 1, 0, 30))

    def test_borrow_procedure_missing_book_rolls_back_cleanly(self):
        before = self.one("SELECT COUNT(*) FROM book_borrow")
        message = self.call_borrow(1, 999999)
        self.assertIn("图书不存在", message)
        self.assertIn("book_id=999999", message)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow"), before)
        self.assertEqual(self.one("SELECT SUM(stock) FROM book"), 998 + 1998 + 498 + 499)

    def test_borrow_procedure_zero_stock_rolls_back_cleanly(self):
        self.execute("UPDATE book SET stock=0 WHERE book_id=3")
        before = self.one("SELECT COUNT(*) FROM book_borrow")
        message = self.call_borrow(1, 3)
        self.assertIn("库存不足", message)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow"), before)
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=3"), 0)

    def test_borrow_procedure_database_error_rolls_back_stock_and_row(self):
        # 用户 999 不存在：INSERT 违反外键，EXIT HANDLER 必须回滚已经执行的库存扣减。
        before = self.one("SELECT COUNT(*) FROM book_borrow")
        message = self.call_borrow(999, 1)
        self.assertIn("借阅失败", message)
        self.assertEqual(self.one("SELECT COUNT(*) FROM book_borrow"), before)
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=1"), 998)

    def test_concurrent_last_copy_borrow_only_one_winner(self):
        self.execute("UPDATE book SET total=1, stock=1 WHERE book_id=4")
        barrier = threading.Barrier(2)
        messages = [None, None]
        errors = []

        def worker(index, uid):
            db = connect()
            try:
                cur = db.cursor()
                barrier.wait(timeout=10)
                cur.execute("CALL p_borrow_transaction(%s, %s, @msg)", (uid, 4))
                cur.execute("SELECT @msg")
                messages[index] = cur.fetchone()[0]
                cur.close()
            except Exception as exc:  # pragma: no cover - 只在并发测试失败时记录
                errors.append(exc)
            finally:
                db.close()

        threads = [threading.Thread(target=worker, args=(i, uid)) for i, uid in enumerate((1, 2))]
        for thread in threads:
            thread.start()
        for thread in threads:
            thread.join(timeout=30)
        self.assertEqual(errors, [])
        self.assertEqual(sum("借阅成功" in (m or "") for m in messages), 1, messages)
        self.assertEqual(sum("库存不足" in (m or "") for m in messages), 1, messages)
        self.assertEqual(self.one("SELECT stock FROM book WHERE book_id=4"), 0)
        self.assertEqual(self.one(
            "SELECT COUNT(*) FROM book_borrow WHERE book_id=4 AND remark='过程借出'"), 1)


class ReportTests(DatabaseTestCase):
    reset_each = False

    def test_generate_report_lists_each_classification(self):
        sets = self.call_sets("p_generate_report")
        text = "\n".join(str(cell) for rows in sets for row in rows for cell in row)
        for piece in ("图书分类资产报表", "E 军事", "F 经济", "T 工业技术", "38,246.40", "报表结束"):
            with self.subTest(piece=piece):
                self.assertIn(piece, text)

    def test_top_reader_report(self):
        sets = self.call_sets("p_top_reader_report")
        text = "\n".join(str(cell) for rows in sets for row in rows for cell in row)
        for piece in ("读者借阅排行榜 Top3", "小影", "小刚", "大梅", "第1名", "第2名", "第3名"):
            with self.subTest(piece=piece):
                self.assertIn(piece, text)

    def test_overdue_report_contains_only_positive_fines(self):
        sets = self.call_sets("p_overdue_users")
        text = "\n".join(str(cell) for rows in sets for row in rows for cell in row)
        self.assertIn("借阅号：6", text)
        self.assertIn("借阅号：7", text)
        self.assertRegex(text, r"滞纳金：￥(?!0\.00)\d+\.\d{2}")
        # 借阅 8 的到期日是将来的示例日期；随着执行日期变化可能出现在报表中，因此不断言它缺席。
        self.assertNotIn("滞纳金：￥0.00", text)

    def test_lost_book_compensation_report(self):
        sets = self.call_sets("p_book_lose_report")
        text = "\n".join(str(cell) for rows in sets for row in rows for cell in row)
        for piece in ("图书遗失赔偿报表", "159.60", "119.60", "153.60"):
            with self.subTest(piece=piece):
                self.assertIn(piece, text)
        self.assertEqual(sum("遗失号：" in line for rows in sets for (line,) in rows), 3)


if __name__ == "__main__":
    unittest.main(verbosity=2)
