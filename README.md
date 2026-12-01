# RAG 智能知识库

一个面向企业内部知识问答的 RAG（检索增强生成）系统。上传文档后自动解析、切分、向量化入库；提问时通过「向量 + 中文全文」双路混合检索、Reranker 精排与 Agentic 多轮检索决策，流式生成带引用标注的答案。

支持文档级权限隔离、语义缓存、增量索引、RAGAS 评测与全链路追踪，并提供 MCP Server，让 Cursor / Claude Desktop 等外部 Agent 直接调用知识库能力。

## 核心特性

- **多格式文档入库**：PDF / Word / Markdown / HTML，Docling 统一解析，自动识别标题层级与表格；Celery 异步处理，上传即返回，前端轮询进度。
- **差异化切分**：按文档类型选择切分策略，参数表按行转键值对描述，避免表格向量化后语义稀疏。
- **混合检索**：pgvector 向量检索 + PostgreSQL `tsvector` / zhparser 中文全文检索双路召回，RRF 融合后经 qwen3-rerank 精排。
- **Agentic RAG**：基于 LangGraph StateGraph 编排检索工作流，LLM Planner 在 `proceed / rewrite_query / switch_route / refuse` 间决策，支持检索循环与多轮上下文化。
- **查询优化**：Query Rewrite、HyDE、Multi-Query 三种策略按问题类型自动路由，模型异常时降级为原始 query。
- **可信回答**：生成 Prompt 约束 `[N]` 引用编号，引用持久化到 `answer_citations`；生成后由 AnswerVerifier 校验一致性，失败则整段替换为拒答。
- **流式输出**：SSE 按固定事件序推送 `message_start → query_route → agent_steps → citations → token → verify_result → message_end`。
- **权限隔离**：JWT + RBAC，文档级 `permission_tags` 在 SQL 层完成可见性过滤，无权限 chunk 不进入上下文。
- **性能优化**：RedisVL 语义缓存（带权限一致性校验）、Redis 滑动窗口限流、按 `chunk_hash` 的增量索引。
- **可观测与评测**：LangSmith 全链路 trace；RAGAS 四项指标 + bad case 归因分类。
- **MCP 集成**：5 个标准化工具，外部 Agent 可直接问答、上传、查询文档状态。

## 技术栈

| 层 | 技术 |
|---|---|
| 后端 | Python 3.12、FastAPI、SQLAlchemy 2.0（async）、Pydantic v2 |
| 工作流 | LangChain、LangGraph（StateGraph） |
| 数据库 | PostgreSQL 16 + pgvector + zhparser |
| 缓存 / 队列 | Redis Stack（RedisVL、RediSearch）、Celery |
| 文档处理 | Docling |
| 模型 | 通义 text-embedding-v3、qwen3-rerank、DeepSeek / 通义千问 |
| 存储 | 腾讯云 COS |
| 观测 | LangSmith、RAGAS |
| 协议 | REST、SSE、MCP |
| 前端 | React 19、TypeScript、Vite、antd、TanStack Query、Zustand |
| 部署 | Docker Compose、Nginx、systemd |

## 系统架构

```
┌─────────────┐      REST / SSE       ┌──────────────────────────────┐
│   前端 SPA   │ ◄───────────────────► │           FastAPI            │
└─────────────┘                        │  路由 / 鉴权 / SSE 流式响应    │
                                       └──────────────┬───────────────┘
                                                      │
                          ┌───────────────────────────┼───────────────────────────┐
                          ▼                           ▼                           ▼
                  ┌───────────────┐           ┌───────────────┐           ┌───────────────┐
                  │  RAG 检索链路  │           │ LangGraph 工作流│           │  权限 / 会话   │
                  │ 改写 → 双路召回 │           │  路由 → 规划    │           │  JWT + RBAC   │
                  │ → RRF → 精排   │           │  → 检索循环     │           │  标签过滤     │
                  └───────┬───────┘           └───────┬───────┘           └───────┬───────┘
                          └───────────────────────────┼───────────────────────────┘
                                                      ▼
                        ┌─────────────────────────────┬─────────────────────────────┐
                        │     PostgreSQL + pgvector    │      Redis + Celery         │
                        │  文档 / chunk / 会话 / 引用    │  缓存 / 会话 / 异步任务队列   │
                        └─────────────────────────────┴─────────────────────────────┘
                                                      │
                                                      ▼
                        ┌───────────────────────────────────────────────────────────┐
                        │  DashScope（Embedding / Rerank / Chat） · 腾讯云 COS        │
                        └───────────────────────────────────────────────────────────┘
```

## 快速开始

### 环境要求

- Python 3.12+、[uv](https://github.com/astral-sh/uv)
- Node.js 20+
- Docker Desktop（用于 PostgreSQL 与 Redis）

### 1. 配置环境变量

```bash
cp .env.example .env
```

至少填写 `EMBEDDING_API_KEY` 与 `CHAT_API_KEY`（DashScope 同一个 key 即可）。COS 凭据可暂时留空，`/api/health/cos` 会返回未配置状态。

### 2. 启动数据库与 Redis

```bash
docker compose up -d
```

PostgreSQL 镜像在 `pgvector/pgvector:pg16` 之上安装了 zhparser，支持中文全文检索。

### 3. 启动后端

```bash
cd backend
uv sync
uv run alembic upgrade head
uv run uvicorn app.main:app --reload --host 0.0.0.0 --port 8000
```

健康检查：

- <http://localhost:8000/api/health>
- <http://localhost:8000/api/health/db>
- <http://localhost:8000/api/health/cos>

接口文档：<http://localhost:8000/docs>

### 4. 启动 Celery Worker

文档解析与向量化在后台执行，需要单独起一个 worker（另开终端）：

```bash
cd backend
uv run celery -A app.celery_app worker -l info
```

### 5. 启动前端

```bash
cd frontend
npm install
npm run gen:api      # 从后端 OpenAPI 生成 TypeScript 接口类型
npm run dev
```

访问 <http://localhost:5173>。

## 配置说明

主要环境变量（完整列表见 `.env.example`）：

| 变量 | 说明 | 默认值 |
|---|---|---|
| `DATABASE_URL` | PostgreSQL 连接串（asyncpg 驱动） | `postgresql+asyncpg://rag:rag@localhost:5432/rag_kb` |
| `REDIS_URL` | Redis 连接串 | `redis://localhost:6379/0` |
| `EMBEDDING_API_KEY` / `CHAT_API_KEY` | DashScope API Key | 空 |
| `EMBEDDING_MODEL` | 向量化模型 | `text-embedding-v3` |
| `CHAT_MODEL` | 生成模型 | `qwen-plus` |
| `RERANK_ENABLED` | 是否启用精排 | `True` |
| `RETRIEVAL_TOP_K` / `RETRIEVAL_MIN_SCORE` | 最终片段数 / 相似度阈值 | `5` / `0.6` |
| `RERANK_MIN_SCORE` | 精排阈值，低于则拒答 | `0.3` |
| `CHUNK_SIZE` / `CHUNK_OVERLAP` | 切分参数 | `600` / `60` |
| `JWT_SECRET` | JWT 签名密钥，生产必须替换 | `changeme...` |
| `DEFAULT_ADMIN_USERNAME` / `PASSWORD` | 首次启动的种子管理员 | `admin` / `admin` |

> 生产环境请务必修改 `JWT_SECRET` 与默认管理员密码。

## API 概览

| 前缀 | 说明 |
|---|---|
| `/api/health` | 服务 / 数据库 / COS 健康检查 |
| `/api/auth` | 登录、当前用户信息 |
| `/api/users`、`/api/roles` | 用户与角色管理（管理员） |
| `/api/documents` | 上传、列表、详情、状态、重试、重建索引、下载、删除 |
| `/api/chat` | 会话管理与 SSE 流式问答 |
| `/api/evaluations` | 评测任务与结果 |
| `/mcp` | MCP Streamable HTTP 端点 |

完整定义见运行后的 `/docs`（OpenAPI）。

## 检索与评测

- **检索召回**：每路召回 `RETRIEVAL_RECALL_TOP_K`（默认 20）条，RRF 融合后取 Top10，精排后保留 `RETRIEVAL_TOP_K`（默认 5）条进入上下文。
- **评测数据**：`backend/app/evaluation/datasets/` 下提供示例数据集与文档。
- **指标**：RAGAS 的 faithfulness / answer relevancy / context precision / context recall；另有关键词命中与拒答正确率。
- **bad case 归因**：按「向量召回缺失 / 关键词召回缺失 / 排序问题 / 生成不忠实」分类，用于指导迭代。

## 部署

推荐的单机部署方式：

- PostgreSQL / Redis 由 Docker Compose 托管，端口仅绑定 `127.0.0.1`
- 后端 uvicorn 与 Celery Worker 由 systemd 守护
- 前端 `npm run build` 产物由 Nginx 托管，`/api` 反向代理到后端
- 配置 SPA 回退：`try_files $uri $uri/ /index.html;`

## 项目结构

```
rag-kb/
├── backend/
│   ├── app/
│   │   ├── api/            # 路由、schemas、依赖注入
│   │   ├── core/           # 配置、安全、日志、限流、可观测性
│   │   ├── db/             # 模型、会话、repositories
│   │   ├── services/       # 业务层（chat / document / user / role / permission）
│   │   ├── retrieval/      # 向量、全文、混合检索
│   │   ├── workflows/      # LangGraph 图与节点
│   │   ├── ingestion/      # 解析、切分、向量化、异步任务
│   │   ├── llm/            # 提示词、查询改写、规划、精排、答案校验
│   │   ├── evaluation/     # 数据集、RAGAS、评分与归因
│   │   ├── mcp_server/     # MCP 工具
│   │   └── storage/        # COS 封装
│   ├── alembic/            # 数据库迁移
│   └── pyproject.toml
├── frontend/
│   └── src/
│       ├── pages/          # 问答、文档、评测、用户、角色
│       ├── components/     # 引用、Agent 步骤、调试面板等
│       ├── api/            # 请求封装与 SSE 客户端
│       └── client/         # OpenAPI 自动生成的类型与 SDK
├── docker-compose.yml
├── postgres.Dockerfile
└── .env.example
```

## Roadmap

- [ ] 接入 Milvus 等专用向量库，支持更大规模数据
- [ ] 补充后端单元测试与接口测试，覆盖权限与检索边界
- [ ] 支持多模态文档（图片、图表）解析
- [ ] Agent 状态持久化（Checkpointer），支持中断恢复
- [ ] 提供 Docker 一键部署与 K8s 部署清单

## License

本项目采用 [PolyForm Noncommercial License 1.0.0](https://polyformproject.org/licenses/noncommercial/1.0.0)。

- **允许**：个人学习、研究、实验与非商业项目使用
- **禁止**：任何商业用途；如需商业授权，请联系作者

完整条款见 [LICENSE](LICENSE)。
