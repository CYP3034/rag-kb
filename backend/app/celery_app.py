"""Celery 应用实例。

启动 worker：`uv run celery -A app.celery_app worker -l info`
任务定义见 `app.ingestion.tasks`，通过 `include` 让 worker 启动时自动发现。
"""

from celery import Celery
from celery.signals import worker_process_init

from app.core.config import settings

celery_app = Celery(
    "rag_knowledge_base",
    broker=settings.celery_broker_url,
    backend=settings.celery_result_backend,
    include=["app.ingestion.tasks"],
)

# 文档入库是「长任务、最终一致」语义：拿到任务先 ack，业务侧用 ingestion_tasks
# 表自己跟踪状态，不靠 broker 重传保证不丢
celery_app.conf.update(
    task_acks_late=False,
    worker_prefetch_multiplier=1,
    # 默认 task 序列化为 json，避免 pickle 引入额外约束
    task_serializer="json",
    result_serializer="json",
    accept_content=["json"],
    timezone="UTC",
    enable_utc=True,
)


@worker_process_init.connect
def _reset_db_pool_after_fork(**_kwargs: object) -> None:
    """prefork 子进程 fork 之后，丢弃从父进程继承来的数据库连接池。

    为什么必须做：asyncpg 的连接**绑定在创建它的 event loop 上**。
    `app/db/session.py` 的 engine 是在模块 import 阶段建的（父进程），
    prefork 模式下子进程 fork 出来后会继承这批连接；但每个任务用
    `asyncio.run()` 起的是**新的** loop，旧连接在新 loop 上一用就报：

        RuntimeError: ... got Future ... attached to a different loop

    表现为任务永远停在 ingestion_tasks=pending、文档卡在 uploading。

    `close=False` 是必须的：不要真的去关这些连接——关闭动作同样要走旧 loop，
    照样会炸。只把它们从池里丢弃，子进程下次取连接时自然新建。
    """
    from app.db.session import engine

    engine.sync_engine.dispose(close=False)
