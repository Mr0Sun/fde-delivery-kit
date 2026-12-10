-- w3d4_fts_search.sql · W3D4 晚上段：关键词检索函数
-- 目标库：postgres
-- 跑法（PowerShell 两步）：
--   docker cp D:\WorkBuddy\FE-work\fde-delivery-kit\sql\w3d4_fts_search.sql pgv:/tmp/w3d4f.sql
--   docker exec pgv psql -U postgres -d postgres -v ON_ERROR_STOP=1 -f /tmp/w3d4f.sql
--   CREATE OR REPLACE 可重复跑，改一次跑一次。
--
-- 签名和语义已经定死（黄金段第 5 节的产出），不要改：
--   入参：keywords text（用户原始查询串，可能带空格、标点、空串）
--         k int，默认 10（返回上限）
--   出参：chunk_id / document_id / content / score
--   排序：score 降序
--   空结果：返回 0 行，不报错、不返回 NULL
--
-- 手册：9.13 表 9.43（websearch_to_tsquery、ts_rank）
--   http://www.postgres.cn/docs/16/functions-textsearch.html
--       12.3.3 排序依据说明（ts_rank 的 normalization 参数）
--   http://www.postgres.cn/docs/16/textsearch-controls.html

CREATE OR REPLACE FUNCTION search_chunks_fts(keywords text, k int DEFAULT 10)
RETURNS TABLE (
    chunk_id    int,
    document_id int,
    content     text,
    score       real
)
LANGUAGE sql
STABLE
AS $$
    -- 所有列都带表别名 c. 前缀：出参也叫 chunk_id/content，不限定会出现
    -- column reference "chunk_id" is ambiguous（作用域没分开）
    SELECT
        c.chunk_id,
        c.document_id,
        c.content,
        -- TODO 3 · 投影：score = ts_rank(tsv, query)
        -- normalization 取 0（默认）：块长都在 500 字上下、长度差异很小，
        -- 不需要按长度罚分；保留原始词频，分数在 0~1 附近可直接比较
        ts_rank(c.tsv, websearch_to_tsquery('simple', keywords))::real AS score
    FROM chunks AS c
    -- TODO 1 + TODO 2 · 匹配条件
    -- websearch_to_tsquery：把用户输入当自然语言解析，空串/空格/标点都不报错
    -- （to_tsquery 遇到带空格或标点会 syntax error，探针 4 已验）
    -- 直接引用生成列 c.tsv，不现场重算 to_tsvector(content)，否则用不上 GIN
    WHERE c.tsv @@ websearch_to_tsquery('simple', keywords)
    -- TODO 4 · 排序：score 降序
    ORDER BY score DESC
    -- TODO 5 · 截断：入参 k 做上限；k<=0 时 LIMIT 不返回行（PostgreSQL 对负数会报错，
    -- 但调用方约定传正整数）
    LIMIT k;
$$;


-- ---------------------------------------------------------------------
-- 收尾自检（函数建好后跑）：
--   \df search_chunks_fts
--     看返回类型是不是 TABLE(chunk_id integer, document_id integer, content text, score real)
--   SELECT * FROM search_chunks_fts('疲劳', 5);
--     应该是 5 行以内、score 非递增
-- ---------------------------------------------------------------------
