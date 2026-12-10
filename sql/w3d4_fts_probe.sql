-- w3d4_fts_probe.sql · W3D4 黄金段探针：tsvector 与中文分词
-- 目标库：postgres（同 ingest.py 的 DSN）
-- 跑法（PowerShell，两步；PowerShell 5.1 不支持 `<` 重定向，2026-12-05 实测）：
--   docker cp D:\WorkBuddy\FE-work\fde-delivery-kit\sql\w3d4_fts_probe.sql pgv:/tmp/w3d4.sql
--   docker exec pgv psql -U postgres -d postgres -f /tmp/w3d4.sql
--   （这次**不加** -v ON_ERROR_STOP=1：探针要允许报错后继续跑下一段）
--
-- ⚠️ 本文件只读，不建表、不改结构。加 tsvector 列和 GIN 索引是晚上的事。
-- ⚠️ 三段各跑一次，输出按 \echo 的分隔线自己截。跑完把输出贴回笔记。

\echo '===== 探针 1 · 纯中文字符串，两种 config 对比 ====='
-- ---------------------------------------------------------------------
-- 探针 1
-- 要测：同一个中文字符串，用 'simple' 和 'english' 两种配置，切出来的 tsvector 差在哪
-- 要回答：切出几个 token？token 边界落在哪？
-- 手册：9.13 表 9.43（to_tsvector 双参数版）；12.2.1 搜索表
--
-- 测试串固定用这一个，别改：企业知识库怎么私有化部署

-- simple：只做小写化与停用词过滤（simple 没有停用词表），不做词干化
\echo '--- simple ---'
SELECT to_tsvector('simple', '企业知识库怎么私有化部署') AS simple_vec;

-- english：在 simple 基础上加英文停用词与 Snowball 词干化；对中文没有额外效果
\echo '--- english ---'
SELECT to_tsvector('english', '企业知识库怎么私有化部署') AS english_vec;


\echo '===== 探针 2 · 真实块：词位数 vs 字符数 ====='
-- ---------------------------------------------------------------------
-- 探针 2
-- 要测：public.chunks 里真实的中文块，喂给 to_tsvector 之后还剩几个词位
-- 要回答：一个 400 多字的块，词位数是多少？这个比值说明什么？
-- 手册：9.13 表 9.43 里的 length(tsvector) 返回的是「词位数」，不是字符数
--
-- 取这两行，别换：
--   chunk_id = 66   （目录块，标题+页码；W6 会拿它当反面样本）
--   一条正常正文块：content 最长的那条（排除 66），记下它的 chunk_id

SELECT
    chunk_id,
    left(content, 20)                              AS 内容开头,
    length(content)                                AS 字符数,
    length(to_tsvector('simple', content))         AS 词位数
FROM chunks
WHERE chunk_id IN (
    66,
    -- 排除 66，取剩下里 content 最长的那条；加 chunk_id 兜底，保证同长度时结果确定
    (SELECT chunk_id FROM chunks WHERE chunk_id <> 66 ORDER BY length(content) DESC, chunk_id LIMIT 1)
)
ORDER BY chunk_id;


\echo '===== 探针 3 · ts_debug 看 token 分类 ====='
-- ---------------------------------------------------------------------
-- 探针 3
-- 要测：parser 到底把中文字符串归进哪个 token 类型
-- 要回答：alias 列出来是什么？为什么它决定了中文没法按词命中？
-- 手册：12.8.1 配置测试（ts_debug）；12.8.2 解析器测试（ts_parse / ts_token_type）
--       12.8.2 有 default parser 全部 tokid 和 alias 的对照表
--
-- 输出列太多，只取这几列：alias / description / token / lexemes

-- ts_debug 会列出每个 token 的 alias、描述、原文片段，以及经过字典处理后剩下的 lexeme
\echo '--- ts_debug ---'
SELECT alias, description, token, lexemes
FROM ts_debug('simple', '企业知识库');

-- default parser 里 alias='word' 的那一行，看官方怎么描述这个类型
\echo '--- ts_token_type ---'
SELECT tokid, alias, description
FROM ts_token_type('default')
WHERE alias = 'word';


\echo '===== 探针 4 · 5 词边界对照（今晚自测基准） ====='
-- ---------------------------------------------------------------------
-- 探针 4
-- 要测：同一批中文词，「字面出现」和「FTS 命中」差多少
-- 要回答：FTS 命中是否可预期？取决于什么？
-- 口径：字面 = content ILIKE '%词%'；FTS = @@ plainto_tsquery('simple', 词)

WITH q(word) AS (
    VALUES ('疲劳'), ('鬼王'), ('次数'), ('喝茶'), ('协战')
)
SELECT
    q.word,
    count(*) FILTER (WHERE c.content ILIKE '%' || q.word || '%') AS 字面出现块数,
    count(*) FILTER (
        WHERE to_tsvector('simple', c.content) @@ plainto_tsquery('simple', q.word)
    ) AS fts命中块数
FROM chunks c
CROSS JOIN q
GROUP BY q.word
ORDER BY q.word;

-- 对照：to_tsquery 把整句当语法解析，直接 syntax error（这是排除它的理由）
\echo '--- to_tsquery 带空格的整句（预期报错，不影响后面的语句） ---'
SELECT to_tsquery('simple', '企业知识库 怎么私有化部署');


\echo '===== 探针结束 ====='
