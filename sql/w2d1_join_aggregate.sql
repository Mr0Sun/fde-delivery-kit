-- W2D1 黄金段：多表 JOIN + 聚合，手写 10 道题
-- 练习数据放在独立 schema：w2d1_lab，不读取或修改现有 public.chunks。
-- 本文件可重复执行；每次执行只重置 w2d1_lab 中的练习数据。

DROP SCHEMA IF EXISTS w2d1_lab CASCADE;
CREATE SCHEMA w2d1_lab;

CREATE TABLE w2d1_lab.documents (
    id INTEGER PRIMARY KEY,
    title TEXT NOT NULL,
    file_path TEXT NOT NULL UNIQUE,
    status TEXT NOT NULL
);

CREATE TABLE w2d1_lab.chunks (
    id SERIAL PRIMARY KEY,
    document_id INTEGER NOT NULL REFERENCES w2d1_lab.documents(id),
    chunk_index INTEGER NOT NULL,
    content TEXT NOT NULL,
    created_at TIMESTAMP NOT NULL
);

INSERT INTO w2d1_lab.documents (id, title, file_path, status) VALUES
    (1, 'RAG 入门', 'samples/rag.pdf', 'ready'),
    (2, '部署手册', 'samples/deploy.docx', 'ready'),
    (3, '空白笔记', 'samples/empty.txt', 'draft'),
    (4, '权限说明', 'samples/scope.md', 'ready'),
    (5, '已归档规范', 'samples/archived.pdf', 'archived');

INSERT INTO w2d1_lab.chunks
    (document_id, chunk_index, content, created_at)
VALUES
    (1, 1, repeat('字', 120), '2026-11-30 09:00:00'),
    (1, 2, repeat('字', 80),  '2026-11-30 09:01:00'),
    (1, 3, repeat('字', 150), '2026-11-30 09:02:00'),
    (1, 4, repeat('字', 90),  '2026-11-30 09:03:00'),
    (2, 1, repeat('字', 200), '2026-11-30 10:00:00'),
    (2, 2, repeat('字', 100), '2026-11-30 10:01:00'),
    (2, 3, repeat('字', 50),  '2026-11-30 10:02:00'),
    (4, 1, repeat('字', 70),  '2026-11-30 11:00:00'),
    (4, 2, repeat('字', 130), '2026-11-30 11:01:00');

-- ============================================================
-- 从这里开始手写。不要在题目区修改表结构和数据。
-- 每题只写一条 SELECT；完成后保留 SQL 和实际执行结果用于评审。
-- ============================================================

-- 第 1 题：列出所有分块及其文档标题。
-- 返回：title、chunk_index、content_length（字符数），按文档 id、chunk_index 升序。
-- 自检：9 行。
SELECT d.title, c.chunk_index, length(c.content) AS content_length
FROM w2d1_lab.chunks c
JOIN w2d1_lab.documents d ON c.document_id = d.id
ORDER BY d.id, c.chunk_index;



-- 第 2 题：统计每个“有分块”的文档有多少个分块。
-- 返回：title、chunk_count，按文档 id 升序。
-- 自检：3 行。
SELECT d.title, COUNT(*) AS chunk_count
FROM w2d1_lab.chunks c
JOIN w2d1_lab.documents d ON c.document_id = d.id
GROUP BY d.id
ORDER BY d.id;



-- 第 3 题：统计全部文档的分块数，没有分块的文档也必须出现，数量显示为 0。
-- 返回：title、chunk_count，按文档 id 升序。
-- 自检：5 行。


-- 第 4 题：统计每个“有分块”文档的总字符数和平均单块字符数。
-- 返回：title、total_chars、avg_chars；平均值保留两位小数，按文档 id 升序。
-- 自检：3 行。


-- 第 5 题：找出分块数大于等于 3 的文档。
-- 返回：title、chunk_count，按 chunk_count 降序、文档 id 升序。
-- 自检：2 行。


-- 第 6 题：找出所有分块合计超过 300 个字符的文档。
-- 返回：title、total_chars，按 total_chars 降序。
-- 自检：2 行。


-- 第 7 题：使用 LEFT JOIN 找出没有任何分块的文档。
-- 返回：title、status，按文档 id 升序。
-- 自检：2 行。


-- 第 8 题：找出字符数高于“全库平均分块字符数”的分块。
-- 返回：title、chunk_index、content_length，按文档 id、chunk_index 升序。
-- 自检：3 行。


-- 第 9 题：找出每个“有分块”文档最新创建的一条分块。
-- 返回：title、chunk_index、created_at，按文档 id 升序。
-- 限制：只用 JOIN、GROUP BY、子查询，不用窗口函数。
-- 自检：3 行。


-- 第 10 题：找出分块数高于“有分块文档的平均分块数”的文档。
-- 返回：title、chunk_count。
-- 自检：1 行。

