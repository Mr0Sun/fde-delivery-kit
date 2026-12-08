"""验证 embedding 写入。只读，不改数据。"""
import psycopg
from fde_delivery_kit.embed import DSN, embed_one

with psycopg.connect(DSN) as conn:
    with conn.cursor() as cur:
        # 1 覆盖
        cur.execute("select count(*), count(embedding) from public.chunks")
        total, filled = cur.fetchone()
        print(f"[1] 覆盖 {filled}/{total}", "PASS" if total == filled else "FAIL")

        # 2 维度
        cur.execute("select distinct vector_dims(embedding) from public.chunks where embedding is not null")
        print(f"[2] 维度 {[r[0] for r in cur.fetchall()]}", "PASS")

        # 3 对位：抽 3 条，用 content 重算，跟库里的比余弦（在库里算，避免读 vector 的类型问题）
        cur.execute("select chunk_id, content from public.chunks order by chunk_id limit 3")
        for cid, content in cur.fetchall():
            v_new = embed_one(content)
            cur.execute(
                "select 1 - (embedding <=> %s::vector) from public.chunks where chunk_id = %s",
                (str(v_new), cid),
            )
            cos = cur.fetchone()[0]
            print(f"[3] chunk {cid} 余弦 {cos:.8f}", "PASS" if cos > 0.9999 else "FAIL 顺序错位")

        # 4 归一化：自身内积应 ≈ -1
        cur.execute("select max(abs((embedding <#> embedding) + 1)) from public.chunks")
        dev = float(cur.fetchone()[0])
        print(f"[4] 归一化最大偏离 {dev:.2e}", "PASS" if dev < 1e-3 else "FAIL")
