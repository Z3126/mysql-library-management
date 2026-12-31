#!/usr/bin/env python3
"""创建/重置最小权限应用账号 library_app（可重复执行）。

应用账号只获得：
  - books.* 上的 SELECT, INSERT, UPDATE, DELETE（视图为 SQL SECURITY INVOKER，读取底层表需要这些权限）；
  - books 库内现有每个存储函数/存储过程上的 EXECUTE（INVOKER 例程以调用者身份执行；
    存储过程内部再调用函数时，调用者也需要该函数的 EXECUTE）。
不授予 CREATE / ALTER / DROP / INDEX / REFERENCES / TRIGGER / CREATE ROUTINE / ALTER ROUTINE /
CREATE USER / FILE / SUPER / GRANT OPTION 等 DDL 或管理权限。

用法（先运行 python tools/db_runner.py init 创建 books 与例程）：
    set APP_DB_PASSWORD=...            # 或 --app-password，建议用环境变量
    python tools/install_app_user.py --app-user library_app --app-host %
密码应通过环境变量 APP_DB_PASSWORD 或 --app-password 传入；不要把真实口令写进仓库。
管理员连接参数读取 MYSQL_HOST、MYSQL_PORT、MYSQL_USER、MYSQL_PWD、MYSQL_BIN。
"""

from __future__ import annotations

import argparse
import os
import re
import shutil
import subprocess
import sys


def default_client() -> str:
    configured = os.getenv("MYSQL_BIN")
    if configured:
        return configured
    for name in ("mysql", "mariadb"):
        found = shutil.which(name)
        if found:
            return found
    return "mysql"


def sql_string(value: str) -> str:
    return "'" + value.replace("\\", "\\\\").replace("'", "''") + "'"


def ident(value: str) -> str:
    if not re.fullmatch(r"[A-Za-z0-9_]+", value):
        raise SystemExit(f"非法标识符：{value!r}（只允许字母、数字、下划线）")
    return "`" + value + "`"


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="安装最小权限应用账号")
    parser.add_argument("--host", default=os.getenv("MYSQL_HOST", "127.0.0.1"))
    parser.add_argument("--port", type=int, default=int(os.getenv("MYSQL_PORT", "3306")))
    parser.add_argument("--admin-user", default=os.getenv("MYSQL_USER", "root"))
    parser.add_argument("--admin-password", default=os.getenv("MYSQL_PWD", ""))
    parser.add_argument("--client", default=default_client())
    parser.add_argument("--database", default="books")
    parser.add_argument("--app-user", default="library_app")
    parser.add_argument("--app-host", default="%", help="应用账号的 host 部分，默认 %%（TCP 连接匹配）")
    parser.add_argument("--app-password", default=os.getenv("APP_DB_PASSWORD", ""))
    parser.add_argument("--show-only", action="store_true", help="只打印将执行的 SQL，不连接数据库")
    return parser


def run_client(args: argparse.Namespace, sql: str, extra: list[str] | None = None) -> subprocess.CompletedProcess:
    env = os.environ.copy()
    if args.admin_password:
        env["MYSQL_PWD"] = args.admin_password
    else:
        env.pop("MYSQL_PWD", None)
    cmd = [
        args.client,
        "--protocol=TCP",
        f"--host={args.host}",
        f"--port={args.port}",
        f"--user={args.admin_user}",
        "--default-character-set=utf8mb4",
        *(extra or []),
    ]
    return subprocess.run(cmd, input=sql.encode("utf-8"), env=env, capture_output=True, timeout=60)


def routine_list(args: argparse.Namespace) -> list[tuple[str, str]]:
    db = sql_string(args.database)
    query = (
        "SELECT ROUTINE_TYPE, ROUTINE_NAME FROM information_schema.ROUTINES "
        f"WHERE ROUTINE_SCHEMA = {db} ORDER BY ROUTINE_TYPE, ROUTINE_NAME;"
    )
    result = run_client(args, query, ["--batch", "--skip-column-names"])
    if result.returncode != 0:
        raise SystemExit(
            "查询例程清单失败：\n" + result.stderr.decode("utf-8", errors="replace")
        )
    rows = []
    for line in result.stdout.decode("utf-8", errors="replace").splitlines():
        if not line.strip():
            continue
        routine_type, name = line.split("\t", 1)
        rows.append((routine_type.strip().upper(), name.strip()))
    return rows


def quote_account(user: str, host: str) -> str:
    return f"{sql_string(user)}@{sql_string(host)}"


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if not args.app_password:
        print("错误：请通过环境变量 APP_DB_PASSWORD 或 --app-password 提供应用账号口令。", file=sys.stderr)
        return 2
    if len(args.app_password) < 8:
        print("错误：应用账号口令至少 8 个字符。", file=sys.stderr)
        return 2
    database = ident(args.database)
    account = quote_account(args.app_user, args.app_host)

    if args.show_only:
        routines = []
    else:
        try:
            routines = routine_list(args)
        except FileNotFoundError:
            print(f"错误：找不到数据库客户端 {args.client!r}，请设置 MYSQL_BIN。", file=sys.stderr)
            return 127

    statements = [
        "SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';",
        f"-- 最小权限应用账号 {args.app_user}@{args.app_host}（可重复执行：先清空旧授权再授予）",
        f"CREATE USER IF NOT EXISTS {account} IDENTIFIED BY {sql_string(args.app_password)};",
        f"ALTER USER {account} IDENTIFIED BY {sql_string(args.app_password)};",
        f"REVOKE ALL PRIVILEGES, GRANT OPTION FROM {account};",
        f"GRANT SELECT, INSERT, UPDATE, DELETE ON {database}.* TO {account};",
    ]
    if routines:
        for routine_type, name in routines:
            if routine_type not in ("FUNCTION", "PROCEDURE"):
                continue
            statements.append(
                f"GRANT EXECUTE ON {routine_type} {database}.{ident(name)} TO {account};"
            )
    else:
        statements.append("-- 未发现例程；请先运行 python tools/db_runner.py init 再执行本脚本。")
    statements.append(f"SHOW GRANTS FOR {account};")
    sql = "\n".join(statements) + "\n"

    if args.show_only:
        sys.stdout.write(sql)
        return 0

    result = run_client(args, sql)
    stdout = result.stdout.decode("utf-8", errors="replace")
    stderr = result.stderr.decode("utf-8", errors="replace")
    if stdout:
        sys.stdout.write(stdout)
    if stderr:
        sys.stderr.write(stderr)
    if result.returncode != 0:
        print(f"安装应用账号失败（退出码 {result.returncode}）。", file=sys.stderr)
        return result.returncode
    print(f"应用账号 {args.app_user}@{args.app_host} 已安装/重置；授权见上方 SHOW GRANTS。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
