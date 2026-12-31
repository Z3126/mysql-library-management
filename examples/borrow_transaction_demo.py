"""调用方掌控事务的借书示例。

用法（先执行任一入口：python tools/db_runner.py init 或 reset --reset-local-books）：
    python -m pip install -r requirements-dev.txt
    python examples/borrow_transaction_demo.py [user_id] [book_id]

依赖环境变量 MYSQL_HOST、MYSQL_PORT、MYSQL_USER、MYSQL_PWD，默认值和测试一致。
脚本自己 START TRANSACTION、调用过程、读取 @msg，再按结果决定 COMMIT 或 ROLLBACK；
p_borrow_transaction 内部没有任何事务控制语句。
"""

from __future__ import annotations

import os
import sys

import pymysql


def main() -> int:
    user_id = int(sys.argv[1]) if len(sys.argv) > 1 else 1
    book_id = int(sys.argv[2]) if len(sys.argv) > 2 else 1

    conn = pymysql.connect(
        host=os.getenv("MYSQL_HOST", "127.0.0.1"),
        port=int(os.getenv("MYSQL_PORT", "3306")),
        user=os.getenv("MYSQL_USER", "root"),
        password=os.getenv("MYSQL_PWD", ""),
        database="books",
        charset="utf8mb4",
        autocommit=True,
    )
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT `stock` FROM `book` WHERE `book_id` = %s", (book_id,))
            before = cur.fetchone()

            cur.execute("START TRANSACTION")
            try:
                cur.execute("CALL p_borrow_transaction(%s, %s, @msg)", (user_id, book_id))
                cur.execute("SELECT @msg")
                message = cur.fetchone()[0]
            except pymysql.MySQLError:
                conn.rollback()
                raise

            if message and message.startswith("借阅成功"):
                conn.commit()
                decision = "COMMIT"
            else:
                conn.rollback()
                decision = "ROLLBACK"

            cur.execute("SELECT `stock` FROM `book` WHERE `book_id` = %s", (book_id,))
            after = cur.fetchone()

            print(f"p_msg: {message}")
            print(f"调用方决定: {decision}")
            print(
                f"book_id={book_id} stock: "
                f"{before[0] if before else None} -> {after[0] if after else None}"
            )
    finally:
        conn.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
