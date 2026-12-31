/* =============================================================================
   图书管理系统 · 视图（11 个）
   只读查询对象，不修改数据。CREATE OR REPLACE VIEW 可重复执行。
   ============================================================================= */

USE `books`;

/* 1. 借阅明细（仅输出业务字段，不暴露密码、身份证号、手机号） */
CREATE OR REPLACE VIEW `v_borrow_info` AS
SELECT b.borrow_id,
       u.user_name,
       k.book_name,
       b.borrow_date,
       b.due_date,
       CASE b.borrow_status WHEN 0 THEN '借出未还' WHEN 1 THEN '已归还' ELSE '已遗失' END AS status_text
FROM `book_borrow` b
JOIN `user` u ON b.user_id = u.user_id
JOIN `book` k ON b.book_id = k.book_id;

/* 2. 用户安全视图：部门为空时显示"未分配" */
CREATE OR REPLACE VIEW `v_user_safe_info` AS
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
CREATE OR REPLACE VIEW `v_user_borrow_stats` AS
SELECT u.user_id,
       u.user_name,
       COUNT(b.borrow_id) AS borrow_count
FROM `user` u
LEFT JOIN `book_borrow` b ON u.user_id = b.user_id
GROUP BY u.user_id, u.user_name;

/* 4. 图书借阅次数：保留从未借出的书，计数为 0 */
CREATE OR REPLACE VIEW `v_book_hot` AS
SELECT k.book_id,
       k.book_name,
       c.classify_name,
       COUNT(b.borrow_id) AS borrow_times
FROM `book` k
LEFT JOIN `book_classify` c ON k.classify_id = c.classify_id
LEFT JOIN `book_borrow` b ON k.book_id = b.book_id
GROUP BY k.book_id, k.book_name, c.classify_name;

/* 5. 借阅次数 Top 3（次数相同时按 user_id 升序） */
CREATE OR REPLACE VIEW `v_top_reader` AS
SELECT user_id, user_name, borrow_count
FROM `v_user_borrow_stats`
ORDER BY borrow_count DESC, user_id ASC
LIMIT 3;

/* 6. 分类库存资产：定价 × 库存，包含直属子分类，按金额降序 */
CREATE OR REPLACE VIEW `v_classify_assets` AS
SELECT c.classify_id,
       c.classify_name,
       COUNT(k.book_id)                      AS book_kinds,
       IFNULL(SUM(k.total),0)                AS total_qty,
       IFNULL(SUM(k.price * k.stock),0.00)   AS assets_amount
FROM `book_classify` c
LEFT JOIN `book` k
       ON k.classify_id = c.classify_id
       OR k.classify_id IN (SELECT s.classify_id FROM `book_classify` s WHERE s.parent_id = c.classify_id)
GROUP BY c.classify_id, c.classify_name
ORDER BY assets_amount DESC;

/* 7. 逾期记录视图：未归还且逾期超过30天 */
CREATE OR REPLACE VIEW `v_overdue_records` AS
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
  AND DATEDIFF(CURDATE(), b.due_date) > 30;

/* 8. 保留一个可修改的轻量视图，便于演示 ALTER VIEW / DROP VIEW */
CREATE OR REPLACE VIEW `v_demo_temp` AS
SELECT book_id, book_name FROM `book`;

/* 9. 用户信息查询视图：一行查出用户 + 部门 + 角色（部门为空显示 NULL，交由前台兜底） */
CREATE OR REPLACE VIEW `user_info_view` AS
SELECT u.user_id      AS user_id,
       u.user_name    AS user_name,
       u.login_name   AS login_name,
       d.dept_name    AS dept_name,
       r.role_name    AS role_name
FROM `user` u
LEFT JOIN `dept` d ON u.dept_id = d.dept_id
JOIN `role` r ON u.role_id = r.role_id;

/* 10. 用户借阅图书查询视图：用户 + 图书 + 借阅（左连还书取得实际归还日期） */
CREATE OR REPLACE VIEW `user_book_borrow_view` AS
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

/* 11. 用户还书查询视图：只保留已产生还书记录的借阅（内连还书表） */
CREATE OR REPLACE VIEW `user_book_return_view` AS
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
