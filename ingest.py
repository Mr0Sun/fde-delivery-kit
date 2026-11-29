# 让类型注解延迟求值：函数签名里的 psycopg.Connection 不必在运行时解析
from __future__ import annotations
# 导入 sys，main() 最终要用 sys.argv 拿命令行参数
import sys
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

# 建表：重复执行也不会报错，但不会修改已存在的表结构
def ensure_schema(conn: psycopg.Connection) -> None:      
    # 建表，IF NOT EXISTS
    # 用上下文管理器开游标，离开 with 时自动关闭游标
    with conn.cursor() as cur:
        # 执行建表 DDL：id 自增主键、文件路径、内容、入库时间
        cur.execute("""
        CREATE TABLE IF NOT EXISTS chunks (
            id SERIAL PRIMARY KEY,
            file_path TEXT NOT NULL,
            chunk_index INTEGER NOT NULL,
            content TEXT NOT NULL,
            start_pos INTEGER NOT NULL,
            end_pos INTEGER NOT NULL,
            created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
        );
        """)
        # 提交事务，让建表真正生效
        conn.commit()

# 读一个文件 → 抽文本 → 分块 → 批量写入 chunks 表, 传每一块的正文文本，不是整个 dict
def load_file(conn: psycopg.Connection, path: Path) -> int:   
    # 返回这份文件入库的块数
    # 按后缀分派到对应的抽取函数
    if path.suffix == ".pdf":
        # PDF：逐页取文字后用 \n 拼接
        content = extract_pdf(path)
    # 后缀是 .docx 时走段落抽取
    elif path.suffix == ".docx":
        # DOCX：只取 paragraphs，表格内容不会被抽到
        content = extract_docx(path)
    # 其他后缀直接拒绝，避免把二进制垃圾写进库
    else:
        # 抛出异常交给调用方处理（当前 main 并没有捕获）
        raise ValueError(f"Unsupported file type: {path.suffix}")
    # 分块，得到 [{"index","text","start","end"}, ...]
    chunks = chunk(content, SIZE, OVERLAP)
    # 开启游标准备批量插入
    with conn.cursor() as cur:
        # executemany：一次网络往返插入多行
        cur.executemany("""
        INSERT INTO chunks (file_path, chunk_index, content, start_pos, end_pos)
        VALUES (%s, %s, %s, %s, %s)
        """, [(str(path), c["index"], c["text"], c["start"], c["end"]) for c in chunks])
        # 整份文件的块一次性提交，保证要么全进、要么全不进
        conn.commit()
    # 返回本次写入的行数，供 main 打印
    return len(chunks)

# 命令行入口：解析参数、连库、逐个文件入库
def main(argv: list[str]) -> int:   
    # 用法：uv run python ingest.py samples/xxx.docx [更多文件...]
    # argv[0] 是脚本名，少于 2 个说明没给文件
    if len(argv) < 2:
        # 打印用法提示
        print("Usage: python ingest.py <file_path> [more_files...]")
        # 返回 1 表示用法错误
        return 1
    # with 块结束时会自动 commit（无异常）或 rollback（有异常）并关闭连接
    with psycopg.connect(DSN) as conn:
        # 先确保表存在，否则后面的 INSERT 会报表不存在
        ensure_schema(conn)
        # 逐个处理命令行传进来的文件
        for path in argv[1:]:
            # 字符串转 Path，方便取后缀和判断存在性
            path = Path(path)
            # 文件不存在就跳过这一个，不影响后面的文件
            if not path.exists():
                # 打印错误信息
                print(f"Error: File {path} does not exist")
                # 继续下一个文件
                continue
            # 真正入库，拿到块数
            num_chunks = load_file(conn, path)
            # 打印每个文件的处理结果
            print(f"Loaded {num_chunks} chunks from {path}")
    # 全部处理完返回 0
    return 0


# 直接运行本文件时才执行（被 import 时不会跑）
if __name__ == "__main__":
    # 把 main() 的返回值作为进程退出码
    raise SystemExit(main(sys.argv))
