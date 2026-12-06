-- w2_schema.sql · W2 收尾动作 C：四张表完整 DDL + 四条约束
-- 目标库：postgres（与 ingest.py 第 15 行的 DSN 一致，库名不是 fde）
-- 跑法（PowerShell，两步；不能用 `<` 重定向，PowerShell 5.1 不支持，2026-12-05 实测报解析错误）：
--   docker cp D:\WorkBuddy\FE-work\fde-delivery-kit\sql\w2_schema.sql pgv:/tmp/w2_schema.sql
--   docker exec pgv psql -U postgres -d postgres -v ON_ERROR_STOP=1 -f /tmp/w2_schema.sql
--   （`-v ON_ERROR_STOP=1`：任何一条语句出错就停，不然后面的语句会在半成品结构上继续跑）
--
-- ⚠️ 这份脚本**只能跑一次**。第 0 段会 DROP 老 chunks、后面是四个 CREATE TABLE，
--    第二次跑会报「relation chunks does not exist」和「relation documents already exists」。
--    要重跑，先把这五张表删掉：
--    docker exec pgv psql -U postgres -d postgres -c "DROP TABLE IF EXISTS quality_checks, sync_state, chunks, documents, chunks_w1_backup;"
--
-- 规矩：下面每一段只留了「要满足什么」和「参考哪个文档小节」，
--       列名、类型、约束写法全部自己写。不写「同上」，不写注释糊弄。

-- =====================================================================
-- 0. 老数据处置（先定这段，再往下写）
-- =====================================================================
-- 现状事实（12/05 实测）：
--   public.chunks 已有 19 行，来自 samples\阴阳师超鬼王.docx
--   列：id / file_path / chunk_index / content / start_pos / end_pos / created_at
--   它是宽表：file_path 直接存在块上，没有 document_id，也没有唯一约束
--   而新结构要求 chunks 挂到 documents 上（约束 4），所以这张老表必须处理
--
-- 默认方案（推荐）：先把老表备份成 chunks_w1_backup，然后 DROP 掉重建。
--   理由：19 行不是资产，样本文件还在 samples\ 里，明天幂等 upsert 会重新入库；
--   迁移方案要给 19 行回填 documents、再加 document_id 列，比重建慢且容易留脏数据。
--   你不同意就改成迁移，但要在下面写清迁移步骤。
--
-- TODO：写「备份 + 删除老表」的两条语句
-- 备份：
CREATE TABLE chunks_w1_backup AS SELECT * FROM chunks;
-- 删除：
DROP TABLE chunks;

-- =====================================================================
-- 1. documents（维表 · 一行 = 一个文件）
-- =====================================================================
-- 粒度来源：动作 A1 —— 一行一个文件，重复入库靠「文件路径唯一」挡住
-- 必须满足：约束 1 · 文件路径唯一（同一路径只允许一条记录）
-- 傍晚课表会往这张表加 file_hash 列，今天先按现有需求建，别提前加
--
-- 要有的列（类型自己定，见 notes/w2-表结构.md 的「动作 C 类型速查」）：
--   主键 / 文件路径 / 标题 / 入库时间
--
-- 文档：5.4.4 主键  5.4.3 唯一约束
--   http://www.postgres.cn/docs/16/ddl-constraints.html#DDL-CONSTRAINTS-UNIQUE-CONSTRAINTS
--   http://www.postgres.cn/docs/16/sql-createtable.html#SQL-CREATETABLE-PARMS-UNIQUE
--
-- TODO：写 CREATE TABLE
CREATE TABLE documents (
    id SERIAL PRIMARY KEY,
    file_path TEXT UNIQUE NOT NULL,
    title TEXT NOT NULL,
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP NOT NULL
);


-- =====================================================================
-- 2. chunks（事实表 · 一行 = 某个文件的第 N 块）
-- =====================================================================
-- 粒度来源：动作 A2 —— 一行一个文件的段落，靠「所属文件 + 块序号」定位
-- 必须满足三条：
--   约束 2 · 「所属文件 + 块序号」唯一  ← 傍晚幂等 upsert 的落点，缺了 ON CONFLICT 无处可写
--   约束 3 · 内容不允许为空，也不允许全空白
--   约束 4 · 必须挂在已存在的 documents 行上；文件删了，块要跟着处理
--
-- 要有的列：
--   主键 / 所属文件（指向 documents 的外键）/ 块序号 / 内容 /
--   在原文里的起止位置 / 入库时间
--
-- 三个提示（不是答案）：
--   · 约束 2 是「两列组合起来唯一」，不是两列各自唯一
--   · 约束 3 的「全空白」要用字符串函数把空格去掉再比；空字符串和 NULL 是两件事，
--     只写 NOT NULL 挡不住全空白
--   · 约束 4 的「文件删了块跟着处理」是外键上的一个动作子句，不是另一条约束
--
-- 文档：
--   5.4.3 唯一约束      http://www.postgres.cn/docs/16/ddl-constraints.html#DDL-CONSTRAINTS-UNIQUE-CONSTRAINTS
--   5.4.1 检查约束      http://www.postgres.cn/docs/16/ddl-constraints.html#DDL-CONSTRAINTS-CHECK-CONSTRAINTS
--   5.4.5 外键          http://www.postgres.cn/docs/16/ddl-constraints.html#DDL-CONSTRAINTS-FK
--   REFERENCES 参数（含 ON DELETE 动作）
--                       http://www.postgres.cn/docs/16/sql-createtable.html#SQL-CREATETABLE-PARMS-REFERENCES
--   字符串函数（找去空白的那个） http://www.postgres.cn/docs/16/functions-string.html
--
-- TODO：写 CREATE TABLE
CREATE TABLE chunks (
    chunk_id  SERIAL PRIMARY KEY,
    document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
    chunk_index INTEGER NOT NULL,
    content TEXT NOT NULL CHECK(TRIM(content) <> ''),
    start_pos INTEGER NOT NULL CHECK(start_pos >= 0),
    end_pos INTEGER NOT NULL CHECK(end_pos >= 0 AND end_pos >= start_pos),
    created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP NOT NULL,
    CONSTRAINT uq_doc_chunk UNIQUE (document_id, chunk_index)
);


-- =====================================================================
-- 3. sync_state（记文件状态，不记文件本身）
-- =====================================================================
-- 粒度来源：动作 A3 —— 记「它最近一次同步是什么样」，和 documents 不重复：
--   documents 记文件是什么（不变的属性），sync_state 记状态和时间（会变的东西）
--
-- 要有的列：主键 / 指向 documents 的外键 / 状态 / 同步时间
-- 状态取值自己定，但要想清楚：同一个文件能不能同时有两条状态记录？
--
-- 文档：5.4.1 检查约束（限定状态取值范围）
--
-- TODO：写 CREATE TABLE
CREATE TABLE sync_state (
    sync_state_id SERIAL PRIMARY KEY,
    document_id INTEGER NOT NULL UNIQUE REFERENCES documents(id) ON DELETE CASCADE,
    status TEXT NOT NULL CHECK(status IN ('syncing', 'synced', 'failed')),
    sync_time TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP NOT NULL
);


-- =====================================================================
-- 4. quality_checks（一行 = 一次校验）
-- =====================================================================
-- 粒度来源：动作 A4 —— 一行代表一次校验，不是一个指标
-- 明天要交三个数字：空 chunk 率 / 长度分布 / 内容重复率
-- 这张表要能存下「哪次校验、什么时候、算出什么」，
-- 也要想清楚三个指标是三个数字挤一列，还是三行
--
-- 要有的列：主键 / 校验时间 / 指标与数值（怎么组织自己定）/ 可选的备注
--
-- TODO：写 CREATE TABLE
CREATE TABLE quality_checks (
    check_id SERIAL PRIMARY KEY,
    check_time TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP NOT NULL,
    check_metrics JSONB NOT NULL,
    check_remark TEXT
);


-- =====================================================================
-- 5. 四条约束实测（不跑这段，动作 C 不算做完）
-- =====================================================================
-- 每条约束手动插一次违规数据，看数据库拒不拒绝。
-- 期望：四条全部报错。报错信息各截一句，写进 notes/w2-表结构.md 的「实测记录」。
--
-- 跑法：**一条一条用 `-c` 单独发**，不要把整段塞进一个文件 ——
--   任何一条报错，后面的语句就不会执行。
--   docker exec pgv psql -U postgres -d postgres -c "把下面某一条粘进来"
--
-- 每条约束的构造都要满足两个前提，缺一个就测不到目标约束：
--   · 目标约束的前置条件必须成立（要撞唯一约束，先得有一条正常记录）
--   · 前面不能有别的约束先拦下来（要测唯一约束，content 就不能是空白）
--
-- 全部测完执行第 5.5 段清场，四张表回到 0 行。

-- ---------------------------------------------------------------------
-- 约束 1 违规：往 documents 插一条 file_path 已存在的记录
-- ---------------------------------------------------------------------
-- 前置：documents 的 title 是 NOT NULL，必须给值；而且空表插第一条不会违反唯一，
--       所以先插一条正常的，第二条同 file_path 才会被 documents_file_path_key 拒。
INSERT INTO documents (file_path, title) VALUES ('/tmp/w2_c1.txt', '约束1测试');
-- 违规：同一 file_path 再插一次
INSERT INTO documents (file_path, title) VALUES ('/tmp/w2_c1.txt', '约束1重复');
--   期望报错：ERROR:  duplicate key value violates unique constraint "documents_file_path_key"
--             DETAIL:  Key (file_path)=(/tmp/w2_c1.txt) already exists.

-- ---------------------------------------------------------------------
-- 约束 2 违规：往 chunks 插一条「同文件 + 同块序号」的记录
-- ---------------------------------------------------------------------
-- 前置：chunks 必须挂在已存在的 documents 行上（否则先撞约束 4 的外键），
--       所以用子查询从上面那条测试文件取 id；content 必须合法（否则先撞约束 3 的 CHECK）。
INSERT INTO chunks (document_id, chunk_index, content, start_pos, end_pos)
SELECT id, 0, '约束2第一块', 0, 6 FROM documents WHERE file_path = '/tmp/w2_c1.txt';
-- 违规：同一 document_id + 同一 chunk_index 再插一次
INSERT INTO chunks (document_id, chunk_index, content, start_pos, end_pos)
SELECT id, 0, '约束2第二块', 6, 12 FROM documents WHERE file_path = '/tmp/w2_c1.txt';
--   期望报错：ERROR:  duplicate key value violates unique constraint "uq_doc_chunk"
--             DETAIL:  Key (document_id)=(1, chunk_index)=(0) already exists.

-- ---------------------------------------------------------------------
-- 约束 3 违规：往 chunks 插一条 content 全是空格的内容
-- ---------------------------------------------------------------------
-- 前置：CHECK 在外键之前求值，所以 document_id 指向哪一行不影响这条。
INSERT INTO chunks (document_id, chunk_index, content, start_pos, end_pos) VALUES (1, 1, ' ', 0, 1);
--   期望报错：ERROR:  new row for relation "chunks" violates check constraint "chunks_content_check"

-- ---------------------------------------------------------------------
-- 约束 4 违规：往 chunks 插一条 document_id 指向不存在文件的记录
-- ---------------------------------------------------------------------
-- 前置：document_id 用一个 documents 里一定没有的值（999），content 给合法值
--       免得先撞约束 3 的 CHECK。
INSERT INTO chunks (document_id, chunk_index, content, start_pos, end_pos) VALUES (999, 1, 'test', 0, 4);
--   期望报错：ERROR:  insert or update on table "chunks" violates foreign key constraint "chunks_document_id_fkey"
--             DETAIL:  Key (document_id)=(999) is not present in table "documents".

-- ---------------------------------------------------------------------
-- 5.5 清场（测完跑这三条，四张表回到 0 行）
-- ---------------------------------------------------------------------
-- chunks 靠外键 ON DELETE CASCADE 跟着 documents 走，删 documents 即可；
-- sync_state / quality_checks 里没插过数据，DELETE 是为了重跑时保持干净。
DELETE FROM chunks;
DELETE FROM documents;
DELETE FROM sync_state;
DELETE FROM quality_checks;

--
-- 收尾验证（自己跑）：
--   \d documents   \d chunks   \d sync_state   \d quality_checks
--   看每张表底部的 Indexes / Check constraints / Foreign-key constraints 三栏
