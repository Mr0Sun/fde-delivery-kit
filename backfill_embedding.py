"""把 chunks.embedding 补齐。可重复跑：只处理 embedding 为空的行。"""
import psycopg
from fde_delivery_kit.embed import DSN, embed_texts


def backfill(conn) -> int:
    """返回本次实际更新的行数。"""
    with conn.cursor() as cur:
        # 1) 取待处理行：SELECT chunk_id, content ... WHERE embedding IS NULL
        #    按 chunk_id 排序只为结果稳定，不影响正确性
        cur.execute("""
        SELECT chunk_id, content
        FROM chunks
        WHERE embedding IS NULL
        ORDER BY chunk_id
        """)
        rows = cur.fetchall()
        # 没有待补的行就直接返回 0，避免空请求打一次 API
        if not rows:
            return 0

        # 2) 从结果里抽出 content 列表，交给 embed_texts 一次拿回全部向量
        #    只传正文：chunk_id 不参与 embedding
        texts = [content for _, content in rows]
        # 返回的向量顺序与入参一致，后面可以按位置 zip 回去
        vectors = embed_texts(texts)

        # 3) 把 chunk_id 和向量 zip 回去，逐条 UPDATE ... SET embedding = %s::vector
        #    str([0.1, 0.2]) → "[0.1, 0.2]"，正好是 pgvector 能识别的文本格式，
        #    psycopg 会把这段字符串原样传给数据库，再由 ::vector 转成向量类型
        for (chunk_id, _), vector in zip(rows, vectors):
            cur.execute(
                "UPDATE chunks SET embedding = %s::vector WHERE chunk_id = %s",
                (str(vector), chunk_id),
            )
    # 显式提交：避免 main 里先打印 updated 再提交的错觉
    conn.commit()
    # 每条 UPDATE 一行，所以行数就是取出来的行数
    return len(rows)


if __name__ == "__main__":
    with psycopg.connect(DSN) as conn:
        print("updated:", backfill(conn))
