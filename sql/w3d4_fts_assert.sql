-- w3d4_fts_assert.sql · W3D4 晚上段断言（先跑这个，红了再写函数）
-- 目标库：postgres
-- 跑法（PowerShell 两步）：
--   docker cp D:\WorkBuddy\FE-work\fde-delivery-kit\sql\w3d4_fts_assert.sql pgv:/tmp/w3d4a.sql
--   docker exec pgv psql -U postgres -d postgres -f /tmp/w3d4a.sql
--
-- 期望值的来源：探针 4 实测（鬼王 32 次出现 0 命中 / 疲劳 30 次命中 8 / 喝茶 4 次命中 2）
-- ⚠️ 断言里 k 一律给 100：比的是「命中块数」，k 必须大于等于期望值，
--    否则 LIMIT 会先把行砍掉，报出来的失败是假阴性。

\echo '===== 断言 1 · 命中块数（k=100）====='
WITH cases(word, expected) AS (
    VALUES ('疲劳', 8), ('喝茶', 2), ('鬼王', 0), ('协战', 0), ('次数', 0)
),
res AS (
    SELECT w.word,
           w.expected,
           (SELECT count(*) FROM search_chunks_fts(w.word, 100))::int AS actual
    FROM cases w
)
SELECT word AS 查询词, expected AS 期望块数, actual AS 实际块数,
       expected = actual AS 通过
FROM res
UNION ALL
SELECT 'ALL_PASS', NULL, NULL, bool_and(expected = actual) FROM res;


\echo '===== 断言 2 · 排序单调（分数序列应从大到小）====='
SELECT array_agg(round(score::numeric, 8)) AS 分数序列
FROM search_chunks_fts('疲劳', 10);


\echo '===== 断言 3 · 健壮性（这几条都不许报错）====='
SELECT '空串' AS 用例, count(*) AS 行数 FROM search_chunks_fts('', 10)
UNION ALL
SELECT '纯空格', count(*) FROM search_chunks_fts('   ', 10)
UNION ALL
SELECT '带空格整句', count(*) FROM search_chunks_fts('企业 知识库', 10)
UNION ALL
SELECT '带标点', count(*) FROM search_chunks_fts('私有化，部署？', 10)
UNION ALL
SELECT '超长串', count(*) FROM search_chunks_fts(repeat('企业知识库', 200), 10);


\echo '===== 断言 4 · 出参签名 ====='
SELECT pg_get_function_result('search_chunks_fts(text,int)'::regprocedure) AS 返回签名;


\echo '===== 断言 5 · k 上限生效 ====='
SELECT count(*) AS 行数_应为3 FROM search_chunks_fts('疲劳', 3);


\echo '===== 断言结束 ====='
