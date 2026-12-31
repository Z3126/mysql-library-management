#!/usr/bin/env python3
"""图书管理系统数据库入口执行器（跨平台，不依赖客户端 SOURCE 的相对路径）。

用法（任意工作目录均可）：
    python tools/db_runner.py init
    python tools/db_runner.py reset --reset-local-books

连接参数从环境变量读取：MYSQL_HOST、MYSQL_PORT、MYSQL_USER、MYSQL_PWD、MYSQL_BIN。
客户端只用标准输入接收 SQL，因此 mysql / mariadb 客户端行为一致，不需要 SOURCE。
reset 是唯一会执行 DROP DATABASE 的代码路径，需同时满足：
  1) 显式传入 --reset-local-books；2) 目标主机必须是本机回环地址。
sql/reset.sql 本身不再包含任何 DROP DATABASE，被误喂给客户端也不会删库。
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SQL_DIR = ROOT / "sql"
DATABASE = "books"
PARTS = (
    "tables.sql",
    "seed.sql",
    "views.sql",
    "functions.sql",
    "procedures.sql",
    "triggers.sql",
    "check.sql",
)
SQL_MODE = (
    "STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,"
    "ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION"
)
LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1"}


def default_client() -> str:
    configured = os.getenv("MYSQL_BIN")
    if configured:
        return configured
    for name in ("mysql", "mariadb"):
        found = shutil.which(name)
        if found:
            return found
    return "mysql"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="图书管理系统数据库入口执行器")
    parser.add_argument("action", choices=("init", "reset"))
    parser.add_argument("--host", default=os.getenv("MYSQL_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.getenv("MYSQL_PORT", "3306")))
    parser.add_argument("--user", default=os.getenv("MYSQL_USER", "root"))
    parser.add_argument("--password", default=os.getenv("MYSQL_PWD", ""))
    parser.add_argument("--client", default=default_client(), help="mysql 或 mariadb 可执行文件")
    parser.add_argument("--database", default=DATABASE)
    parser.add_argument("--timeout", type=int, default=180)
    parser.add_argument(
        "--reset-local-books", action="store_true",
        help="显式确认：销毁并重建本机回环地址上的 books 数据库（仅本地课程/专用测试实例）",
    )
    return parser


def client_command(args: argparse.Namespace) -> list[str]:
    return [
        args.client,
        "--protocol=TCP",
        f"--host={args.host}",
        f"--port={args.port}",
        f"--user={args.user}",
        "--default-character-set=utf8mb4",
    ]


def run_sql(args: argparse.Namespace, sql: str, label: str) -> int:
    env = os.environ.copy()
    if args.password:
        env["MYSQL_PWD"] = args.password
    else:
        env.pop("MYSQL_PWD", None)
    try:
        result = subprocess.run(
            client_command(args),
            input=sql.encode("utf-8"),
            cwd=str(ROOT),
            env=env,
            capture_output=True,
            timeout=args.timeout,
        )
    except FileNotFoundError:
        print(f"错误：找不到数据库客户端 {args.client!r}，请设置 MYSQL_BIN。", file=sys.stderr)
        return 127
    stdout = result.stdout.decode("utf-8", errors="replace")
    stderr = result.stderr.decode("utf-8", errors="replace")
    if stdout:
        sys.stdout.write(stdout)
    if stderr:
        sys.stderr.write(stderr)
    if result.returncode != 0:
        print(f"\n{label} 执行失败（客户端退出码 {result.returncode}）。", file=sys.stderr)
    return result.returncode


def build_script(args: argparse.Namespace, reset: bool) -> str:
    database = args.database.replace("`", "``")
    pieces = [f"SET SESSION sql_mode = '{SQL_MODE}';"]
    if reset:
        pieces.append(f"DROP DATABASE IF EXISTS `{database}`;")
        pieces.append(
            f"CREATE DATABASE `{database}` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;"
        )
    else:
        pieces.append(
            f"CREATE DATABASE IF NOT EXISTS `{database}` DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;"
        )
    pieces.append(f"USE `{database}`;")
    for name in PARTS:
        path = SQL_DIR / name
        if not path.is_file():
            raise FileNotFoundError(f"缺少 SQL 文件：{path}")
        pieces.append(f"\n/* ===== {name} ===== */\n")
        pieces.append(path.read_text(encoding="utf-8"))
    return "\n".join(pieces)


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    reset = args.action == "reset"

    if reset:
        # 护栏一：必须显式确认，缺省绝不销毁
        if not args.reset_local_books:
            print(
                "拒绝执行 reset：这会删除整个 books 数据库。"
                "确认目标是没有需要保留数据的本机课程/测试实例后，"
                "请显式追加 --reset-local-books（仅允许本机回环地址）。",
                file=sys.stderr,
            )
            return 2
        # 护栏二：只允许本机回环目标，防止误指向共享/远端实例
        if args.host.strip().lower() not in LOOPBACK_HOSTS:
            print(
                f"拒绝执行 reset：目标主机 {args.host!r} 不是本机回环地址（127.0.0.1/localhost/::1）。"
                " reset 只允许用于本机课程/专用测试实例。",
                file=sys.stderr,
            )
            return 2

    try:
        script = build_script(args, reset=reset)
    except FileNotFoundError as exc:
        print(f"错误：{exc}", file=sys.stderr)
        return 2
    return run_sql(args, script, "reset" if reset else "init")


if __name__ == "__main__":
    raise SystemExit(main())
