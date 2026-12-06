# 让类型注解延迟求值：函数签名里的 psycopg.Connection 不必在运行时解析
from __future__ import annotations
# 导入 sys，main() 最终要用 sys.argv 拿命令行参数
import sys
# hashlib 用来算文件指纹（sha256）
import hashlib
# Path 用来做后缀判断和存在性检查
from pathlib import Path
# PostgreSQL 驱动（psycopg 3）
import psycopg
# 从自己的包里导入两个抽取函数，把 PDF / DOCX 转成纯文本
from fde_delivery_kit.parse import extract_pdf, extract_docx
# 导入分块函数，把长文本切成带 index 的块
from fde_delivery_kit.chunk import chunk

# 数据库连接串：用户名 / 密码 / 主机 / 端口 / 库名
DSN = "postgresql://postgres:postgres@localhost:5432/postgres"
# 分块参数：每块 500 字，相邻块重叠 50 字
SIZE, OVERLAP = 500, 50

# 建表 + 补列：重复执行也不会报错，但不会修改已存在的表结构
def ensure_schema(conn: psycopg.Connection) -> None:
    # 建表，IF NOT EXISTS
    # 用上下文管理器开游标，离开 with 时自动关闭游标
    with conn.cursor() as cur:
        # 建文档表：一行 = 一个文件，file_path 唯一挡住重复入库
        cur.execute("""
        CREATE TABLE IF NOT EXISTS documents (
            id SERIAL PRIMARY KEY,
            file_path TEXT UNIQUE NOT NULL,
            title TEXT NOT NULL,
            created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP NOT NULL
        );
        """)
        # 步 1：给 documents 补一列指纹（sha256 的 64 位十六进制，用 TEXT 存）
        # IF NOT EXISTS：表已存在、列已加过时重跑不会报错
        cur.execute("""
        ALTER TABLE documents ADD COLUMN IF NOT EXISTS file_hash TEXT;
        """)
        # 提交事务，让建表和加列真正生效
        conn.commit()
        # 建块表：一行 = 某个文件的第 N 块
        cur.execute("""
        CREATE TABLE IF NOT EXISTS chunks (
            chunk_id SERIAL PRIMARY KEY,
            document_id INTEGER NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
            chunk_index INTEGER NOT NULL,
            content TEXT NOT NULL CHECK(TRIM(content) <> ''),
            start_pos INTEGER NOT NULL CHECK(start_pos >= 0),
            end_pos INTEGER NOT NULL CHECK(end_pos >= 0 AND end_pos >= start_pos),
            created_at TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP NOT NULL,
            CONSTRAINT uq_doc_chunk UNIQUE (document_id, chunk_index)
        );
        """)
        # 提交事务，让建表真正生效
        conn.commit()

# 把一份文件同步进库：指纹没变就跳过，变了就删旧块重插
# 返回 (状态, 块数)，状态是 added / skipped / updated 之一
def load_file(conn: psycopg.Connection, path: Path) -> tuple[str, int]:
    # 按后缀分派到对应的抽取函数
    if path.suffix == ".pdf":
        # PDF：逐页取文字后用 \n 拼接
        extract = extract_pdf
    # 后缀是 .docx 时走段落抽取
    elif path.suffix == ".docx":
        # DOCX：只取 paragraphs，表格内容不会被抽到
        extract = extract_docx
    # 其他后缀直接拒绝，避免把二进制垃圾写进库
    else:
        # 抛出异常交给调用方处理（当前 main 并没有捕获）
        raise ValueError(f"Unsupported file type: {path.suffix}")

    # 步 2：读原始字节算指纹，hexdigest 得到 64 位十六进制字符串
    file_hash = hashlib.sha256(path.read_bytes()).hexdigest()

    # 开启游标做查询和写入
    with conn.cursor() as cur:
        # 步 3 第一步：先查这个 file_path 在不在，在的话旧指纹是什么
        cur.execute(
            "SELECT id, file_hash FROM documents WHERE file_path = %s",
            (str(path),),
        )
        row = cur.fetchone()

        # 分支二：文件存在且指纹相同 → 内容没变，连抽取和分块都省了
        if row is not None and row[1] == file_hash:
            # 什么都不写，直接告诉调用方跳过
            return "skipped", 0

        # 只有走到这里才需要真正抽文本、切块（省掉未变文件的开销）
        content = extract(path)
        chunks = chunk(content, SIZE, OVERLAP)

        # 分支一：没有这条记录 → 新文件，插 documents 拿 id，再插 chunks
        if row is None:
            cur.execute("""
            INSERT INTO documents (file_path, title, file_hash)
            VALUES (%s, %s, %s)
            RETURNING id
            """, (str(path), path.stem, file_hash))
            document_id = cur.fetchone()[0]
            # 批量插入所有块
            _insert_chunks(cur, document_id, chunks)
            # 文档 + 块同属一个事务，一起提交
            conn.commit()
            # 计数单位是文件：新增 1
            return "added", len(chunks)

        # 分支三：有记录但指纹不同 → 内容变了
        document_id = row[0]
        # 先删这个文件的旧块（旧块数量和新块数量可能不同，必须清干净）
        cur.execute("DELETE FROM chunks WHERE document_id = %s", (document_id,))
        # 再更新指纹，避免下次重复处理
        cur.execute(
            "UPDATE documents SET file_hash = %s WHERE id = %s",
            (file_hash, document_id),
        )
        # 插入新块
        _insert_chunks(cur, document_id, chunks)
        # 删 + 改 + 插在同一事务里提交
        conn.commit()
        # 内容变化：既算 added 也算 deleted（计数单位仍是文件）
        return "updated", len(chunks)

# 批量写入一个文件的所有块；ON CONFLICT 让同一个 (document_id, chunk_index) 可以安全重写
def _insert_chunks(
    cur: psycopg.Cursor,
    document_id: int,
    chunks: list[dict],
) -> None:
    # executemany：一次网络往返插入多行
    cur.executemany("""
    INSERT INTO chunks (document_id, chunk_index, content, start_pos, end_pos)
    VALUES (%s, %s, %s, %s, %s)
    ON CONFLICT (document_id, chunk_index) DO UPDATE
    SET content = EXCLUDED.content,
        start_pos = EXCLUDED.start_pos,
        end_pos = EXCLUDED.end_pos
    """, [
        # 传每一块的正文文本和位置，不是整个 dict
        (document_id, c["index"], c["text"], c["start"], c["end"])
        for c in chunks
    ])

# 命令行入口：解析参数、连库、逐个文件同步
def main(argv: list[str]) -> int:
    # 用法：uv run python ingest.py samples/xxx.docx [更多文件...]
    # argv[0] 是脚本名，少于 2 个说明没给文件
    if len(argv) < 2:
        # 打印用法提示
        print("Usage: python ingest.py <file_path> [more_files...]")
        # 返回 1 表示用法错误
        return 1
    # 步 4：计数单位是文件，不是块
    counts = {"added": 0, "skipped": 0, "deleted": 0}
    # with 块结束时会自动 commit（无异常）或 rollback（有异常）并关闭连接
    with psycopg.connect(DSN) as conn:
        # 先确保表 / 指纹列存在，否则后面的 SQL 会报错
        ensure_schema(conn)
        # 逐个处理命令行传进来的文件
        for path in argv[1:]:
            # 字符串转 Path，再取绝对路径：库里 file_path 必须与工作目录无关，
            # 否则换个目录跑同一份文件，字符串不同会被当成新文件重复入库
            path = Path(path).resolve()
            # 文件不存在就跳过这一个，不影响后面的文件
            if not path.exists():
                # 打印错误信息
                print(f"Error: File {path} does not exist")
                # 继续下一个文件
                continue
            # 真正同步，拿到状态和块数
            status, num_chunks = load_file(conn, path)
            # 按状态累加：updated 同时计入 added 和 deleted
            if status == "skipped":
                counts["skipped"] += 1
            else:
                counts["added"] += 1
                if status == "updated":
                    counts["deleted"] += 1
            # 打印每个文件的处理结果
            if status == "skipped":
                print(f"skipped  {path}（指纹未变）")
            else:
                print(f"{status:<8} {path}  chunks={num_chunks}")
    # 汇总：跑完能看到三个总数
    print(f"\nadded={counts['added']} skipped={counts['skipped']} deleted={counts['deleted']}")
    # 全部处理完返回 0
    return 0


# 直接运行本文件时才执行（被 import 时不会跑）
if __name__ == "__main__":
    # 把 main() 的返回值作为进程退出码
    raise SystemExit(main(sys.argv))
