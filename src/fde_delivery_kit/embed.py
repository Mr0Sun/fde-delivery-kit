"""文本 → 向量。对外只暴露 embed_texts / embed_one 两个函数。"""
from __future__ import annotations
import os
import requests
import psycopg
import time
# 数据库连接串：用户名 / 密码 / 主机 / 端口 / 库名
DSN = "postgresql://postgres:postgres@localhost:5432/postgres"

# 1) 配置区：模型名、base_url、key 从环境变量读（不要在代码里写明文 key）
model_name = "BAAI/bge-m3"
base_url = "https://api.siliconflow.cn/v1/embeddings"
# 让配置加载器去读环境变量
import dotenv
dotenv.load_dotenv()
api_key = os.getenv("SILICONFLOW_API_KEY")

# 2) 业务函数：批量
def embed_texts(texts: list[str]) -> list[list[float]]:
    """一次请求拿回多条向量，返回顺序与入参一致。"""
    response = requests.post(
        base_url,
        headers={"Authorization": f"Bearer {api_key}"},
        json={
          "model": model_name,
          "input": texts,
          "encoding_format": "float"
        },
    )
    # 判断一下response 状态码 不属于2xx时，直接抛异常
    if response.status_code not in range(200, 299):
        raise Exception(f"请求失败，状态码: {response.status_code}")
    # 3. 解析返回结果
    return [item["embedding"] for item in response.json()["data"]]

# 3) 业务函数：单条（内部转调 embed_texts，不要重复写请求逻辑）
def embed_one(text: str) -> list[float]:
    """单条文本 → 向量。"""
    return embed_texts([text])[0]

# 4) 入口判断：单条试跑 + 打印维度与耗时
if __name__ == "__main__":
    # 输入文本从表 public.chunks 读取，主键是chunk_id，SELECT chunk_id, content FROM chunks ORDER BY chunk_id LIMIT 1
    

    with psycopg.connect(DSN) as conn:
        with conn.cursor() as cur:
            cur.execute("SELECT content FROM chunks ORDER BY chunk_id LIMIT 1")
            row = cur.fetchone()
            if row:
                text = row[0]
                # 计算一下调用耗时 1. 记录开始时间
                start_time = time.perf_counter()
                print(text)
                print(len(embed_one(text)))
                # 2. 记录结束时间
                end_time = time.perf_counter()
                print(f"耗时: {end_time - start_time} 秒")
