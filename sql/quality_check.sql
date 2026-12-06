
-- quality_check.sql · W2 质量校验 3 项
-- 跑法（PowerShell 两步）：
--   docker cp D:\WorkBuddy\FE-work\fde-delivery-kit\sql\quality_check.sql pgv:/tmp/quality_check.sql
--   docker exec pgv psql -U postgres -d postgres -v ON_ERROR_STOP=1 -f /tmp/quality_check.sql
-- 表是chunks，指标本质差的都是（块）属性，在chunks.content 这一列

-- 指标 1 · 空 chunk 率：先查两个原始数，报告里再相除
--   空块数，判据 length(trim(content)) = 0
--   注意是数“块”，所以用 count(*)，不要 count(distinct document_id)（那是数文件）
--   （你来写 SELECT）
SELECT count(*) FROM chunks WHERE length(trim(content)) = 0;

--   总块数（同样数“块”，不是数文件）
--   （你来写 SELECT）
SELECT count(*) AS total_chunks
FROM chunks;



-- 指标 2 · 长度分布：length(content) 的 min / max / avg，一条 SELECT
--   （你来写）
SELECT
    min(length(content)) AS min_len,
    max(length(content)) AS max_len,
    avg(length(content)) AS avg_len
FROM chunks;

-- 指标 3 · 内容重复率：先查两个原始数，报告里再相除
--   去重内容数，判据 count(distinct content)
--   （你来写 SELECT）
SELECT count(DISTINCT content) AS distinct_contents
FROM chunks;
--   （总块数 = 指标 1 里的那个，不用重复查）
