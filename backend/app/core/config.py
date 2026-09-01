"""应用配置:从根目录.env 读取环境变量并暴露 settings 单例。"""

from functools import lru_cache
from pathlib import Path

from pydantic_settings import BaseSettings, SettingsConfigDict

# 定位到仓库根目录,让.env文件的路径不受启动方式影响
PROJECT_ROOT = Path(__file__).resolve().parents[3]


class Settings(BaseSettings):
    model_config = SettingsConfigDict(
        env_file=PROJECT_ROOT / ".env",
        env_file_encoding="utf-8",
        extra="ignore",  # 忽略.env里多余的变量
        case_sensitive=False,
    )

    app_name: str = "rag-knowledge-base"
    log_level: str = "INFO"

    # 数据库配置
    database_url: str = "postgresql+asyncpg://rag:rag@localhost:5432/rag_kb"

    # COS 相关（真实值从 .env 读取）
    cos_secret_id: str = ""
    cos_secret_key: str = ""
    cos_region: str = ""
    cos_bucket: str = ""

    # CORS 跨域配置
    cors_origins: str = "http://localhost:5173"

    @property
    def cors_origin_list(self) -> list[str]:
        return [o.strip() for o in self.cors_origins.split(",") if o.strip()]

    @property
    def cos_configured(self) -> bool:
        return bool(self.cos_secret_id and self.cos_secret_key and self.cos_bucket)

    #=== Embedding(DashScope OpenAI 兼容协议) ====
    embedding_api_key:str = ""
    embedding_base_url:str = "https://dashscope.aliyuncs.com/compatible-model/v1"
    embedding_model: str = "text-embedding-v3"
    # 维度需与 alembic 迁移中 Vector(N)保持一致;改维度需要重建表
    embedding_dim: int = 1024
    embedding_batch_size: int = 10

    # ===== 文档上传与切分
    upload_max_size_mb: int = 50
    chunk_size: int = 600
    chunk_overlap: int = 60


# 保证Settings全局只实例化一次
@lru_cache(maxsize=1)
def get_settings() -> Settings:
    return Settings()


settings = get_settings()
