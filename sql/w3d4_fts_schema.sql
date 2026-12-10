-- w3d4_fts_schema.sql · W3D4 晚上段：给 chunks 加 tsvector 生成列 + GIN 索引
-- 目标库：postgres
-- 跑法（PowerShell 两步，结构脚本必须一条不落，所以要 ON_ERROR_STOP）：
--   docker cp D:\WorkBuddy\FE-work\fde-delivery-kit\sql\w3d4_fts_schema.sql pgv:/tmp/w3d4s.sql
--   docker exec pgv psql -U postgres -d postgres -v ON_ERROR_STOP=1 -f /tmp/w3d4s.sql
--
-- ⚠️ 本文件要求**可重复跑**：两条语句都带 IF NOT EXISTS，跑第二遍不报错。
-- ⚠️ 加生成列会立刻重写并回填全表（38 行，秒级）；回填期间表被锁，pgv 里没别的连接就无所谓。
--
-- 手册：12.2.2 创建索引（生成列的示例语句在这一节结尾）
--   http://www.postgres.cn/docs/16/textsearch-tables.html#TEXTSEARCH-TABLES-INDEX

-- ---------------------------------------------------------------------
-- TODO 1 · 加生成列
--   列名：tsv      类型：tsvector
--   由 content 生成，config 用 simple，STORED
--   提示：生成列表达式必须是 immutable 的，双参数 to_tsvector 满足（已实测）
-- ---------------------------------------------------------------------
-- 双参数版 to_tsvector('simple', content) 是 immutable 的，所以可以做生成列；
-- STORED 会把结果落盘，插入/更新 content 时自动重算
ALTER TABLE chunks
    ADD COLUMN IF NOT EXISTS tsv tsvector
    GENERATED ALWAYS AS (to_tsvector('simple', content)) STORED;


-- ---------------------------------------------------------------------
-- TODO 2 · 在 tsv 上建 GIN 索引
--   索引名：chunks_tsv_gin
--   提示：GIN 是文本搜索首选索引类型，见 12.9 节
-- ---------------------------------------------------------------------
-- GIN 适合 tsvector：一个块对应多个词位，倒排结构能一次定位多个 token
CREATE INDEX IF NOT EXISTS chunks_tsv_gin
    ON chunks USING gin (tsv);


-- ---------------------------------------------------------------------
-- 收尾自检（跑完执行，确认两件事）：
--   \d chunks
--     看 tsv 那行有没有 Generated 标记，看 Indexes 栏有没有 chunks_tsv_gin
--   SELECT count(*) FROM chunks WHERE tsv IS NOT NULL;
--     应该等于 38（回填成功）
-- ---------------------------------------------------------------------
