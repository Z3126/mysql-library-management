/* =============================================================================
   图书管理系统 · 视图（10 个）
   只读查询对象，不修改数据。CREATE OR REPLACE VIEW 可重复执行。
   全部显式 SQL SECURITY INVOKER + DEFINER=CURRENT_USER：
     - 以调用者账号的权限读取底层表，不依赖创建者账号存在；
     - 应用账号因此需要底层表的 SELECT 权限（见 tools/install_app_user.py）。
   已移除无业务用途的演示视图 v_demo_temp。
   ============================================================================= */

SET SESSION sql_mode = 'STRICT_ALL_TABLES,ONLY_FULL_GROUP_BY,NO_ZERO_IN_DATE,NO_ZERO_DATE,ERROR_FOR_DIVISION_BY_ZERO,NO_ENGINE_SUBSTITUTION';

USE `books`;

/* 1. 借阅明细（仅输出业务字段，不暴露密码等敏感列） */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `v_borrow_info` AS
SELECT b.borrow_id,
       u.user_name,
       k.book_name,
       b.borrow_date,
       b.due_date,
       CASE b.borrow_status WHEN 0 THEN '借出未还' WHEN 1 THEN '已归还' ELSE '已遗失' END AS status_text
FROM `book_borrow` b
JOIN `user` u ON b.user_id = u.user_id
JOIN `book` k ON b.book_id = k.book_id;

/* 2. 用户安全视图：部门为空时显示"未分配"；不包含密码或敏感个人信息 */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `v_user_safe_info` AS
SELECT u.user_id,
       u.user_name,
       u.login_name,
       IFNULL(d.dept_name,'未分配') AS dept_name,
       r.role_name,
       u.create_time
FROM `user` u
LEFT JOIN `dept` d ON u.dept_id = d.dept_id
JOIN `role` r ON u.role_id = r.role_id;

/* 3. 读者借阅统计：保留未借阅的读者，计数为 0 */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `v_user_borrow_stats` AS
SELECT u.user_id,
       u.user_name,
       COUNT(b.borrow_id) AS borrow_count
FROM `user` u
LEFT JOIN `book_borrow` b ON u.user_id = b.user_id
GROUP BY u.user_id, u.user_name;

/* 4. 图书借阅次数：保留从未借出的书，计数为 0；已归档图书不进入借阅热度榜 */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `v_book_hot` AS
SELECT k.book_id,
       k.book_name,
       c.classify_name,
       COUNT(b.borrow_id) AS borrow_times
FROM `book` k
LEFT JOIN `book_classify` c ON k.classify_id = c.classify_id
LEFT JOIN `book_borrow` b ON k.book_id = b.book_id
WHERE k.is_archived = 0
GROUP BY k.book_id, k.book_name, c.classify_name;

/* 5. 借阅次数 Top 3：并列名次用 DENSE_RANK 窗口函数，名次相同按 user_id 升序展示。
      并列第 3 名会全部出现（不再用 LIMIT 3 任意截断），rank_no 为 1/2/3 的名次。 */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `v_top_reader` AS
SELECT ranked.user_id,
       ranked.user_name,
       ranked.borrow_count,
       ranked.rank_no
FROM (
  SELECT s.user_id,
         s.user_name,
         s.borrow_count,
         DENSE_RANK() OVER (ORDER BY s.borrow_count DESC) AS rank_no
  FROM `v_user_borrow_stats` s
) ranked
WHERE ranked.rank_no <= 3;

/* 6. 分类库存资产：按每个分类的直属图书统计（不把子分类的图重复累加到父分类）。
       父分类与子分类各算各的直属种类数/总册数/资产额；对全部分类金额求和等于全局 SUM(price*stock)。
       已归档图书不计入资产。 */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `v_classify_assets` AS
SELECT c.classify_id,
       c.classify_name,
       COUNT(k.book_id)                      AS book_kinds,
       IFNULL(SUM(k.total),0)                AS total_qty,
       IFNULL(SUM(k.price * k.stock),0.00)   AS assets_amount
FROM `book_classify` c
LEFT JOIN `book` k
       ON k.classify_id = c.classify_id
      AND k.is_archived = 0
GROUP BY c.classify_id, c.classify_name
ORDER BY assets_amount DESC;

/* 7. 逾期记录视图：未归还且已超过应还日期（应还日期 = 借阅日 + 30 天借期）。
       逾期判定只有"今天晚于应还日期"这一个条件，不再额外要求逾期超过 30 天。
       overdue_days = 已逾期天数；f_calc_fine 的 1–10 / 11–30 / >30 是滞纳金分段，不是逾期判定阈值。 */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `v_overdue_records` AS
SELECT b.borrow_id,
       u.user_name,
       k.book_name,
       b.borrow_date,
       b.due_date,
       DATEDIFF(CURDATE(), b.due_date) AS overdue_days
FROM `book_borrow` b
JOIN `user` u ON b.user_id = u.user_id
JOIN `book` k ON b.book_id = k.book_id
WHERE b.borrow_status = 0
  AND b.due_date < CURDATE();

/* 8. 用户信息查询视图：一行查出用户 + 部门 + 角色（部门为空显示 NULL，交由前台兜底） */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `user_info_view` AS
SELECT u.user_id      AS user_id,
       u.user_name    AS user_name,
       u.login_name   AS login_name,
       d.dept_name    AS dept_name,
       r.role_name    AS role_name
FROM `user` u
LEFT JOIN `dept` d ON u.dept_id = d.dept_id
JOIN `role` r ON u.role_id = r.role_id;

/* 9. 用户借阅图书查询视图：用户 + 图书 + 借阅（左连还书取得实际归还日期） */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `user_book_borrow_view` AS
SELECT u.user_id     AS user_id,
       u.login_name  AS login_name,
       u.user_name   AS user_name,
       b.book_name   AS book_name,
       b.publisher   AS publisher,
       bb.borrow_date AS borrow_date,
       br.return_date AS return_date
FROM `book_borrow` bb
JOIN `user` u ON bb.user_id = u.user_id
JOIN `book` b ON bb.book_id = b.book_id
LEFT JOIN `book_return` br ON br.borrow_id = bb.borrow_id;

/* 10. 用户还书查询视图：只保留已产生还书记录的借阅（内连还书表） */
CREATE OR REPLACE ALGORITHM=UNDEFINED DEFINER=CURRENT_USER SQL SECURITY INVOKER VIEW `user_book_return_view` AS
SELECT u.user_id     AS user_id,
       u.login_name  AS login_name,
       u.user_name   AS user_name,
       b.book_name   AS book_name,
       bb.borrow_date AS borrow_date,
       br.return_date AS return_date
FROM `book_return` br
JOIN `book_borrow` bb ON br.borrow_id = bb.borrow_id
JOIN `user` u ON bb.user_id = u.user_id
JOIN `book` b ON bb.book_id = b.book_id;

/* 清理旧版本遗留的演示视图（可重复执行） */
DROP VIEW IF EXISTS `v_demo_temp`;
