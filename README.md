# 知伴 · 校园多智能体助手

知伴是一个校园多智能体助手，提供日常聊天、心理支持知识检索和风险提示。学生端支持流式对话和历史会话，管理端可以查看报告、个案、预警和 Agent 执行记录。

后端使用 Python 和 FastAPI。Harness 负责一轮请求的处理，理解、安全、上下文和回复角色通过黑板协作。知识检索采用 Chroma + BM25，Excel 台账、个案和邮件预警由后台队列处理。

## 功能概览

| 能力 | 实现方式 |
| --- | --- |
| 多角色协作 | 协调器按任务优先级调度角色，各角色通过黑板提交结果、交换消息 |
| 业务 Harness | 处理输入脱敏、会话校验、Runtime 调用、报告保存和工具派发 |
| 上下文管理 | MySQL 完整消息、Redis 近期窗口、规则压缩与模型摘要，按需构造本轮输入 |
| 知识增强 | Chroma 向量召回 + BM25、分数融合、本地规则重排和相邻块扩展 |
| 流式对话 | SSE 输出消息增量，保存完整回复并支持历史会话查询 |
| 风险后处理 | 风险规则与模型评估，生成报告，后台处理 Excel 台账、个案及 SMTP / 日志预警 |
| MCP 与 Skill | stdio MCP 工具服务，7 个 Skill 提供场景提示和交接模板 |
| 调试与评测 | 后台查看 Trace、任务和死信，脚本分别评测检索、风险分类、回复质量及多 Agent 效果 |

## 整体架构

```mermaid
flowchart TD
    U[学生端] --> API[FastAPI / 鉴权 / SSE]
    API --> H[业务 Harness]
    H --> R[多 Agent Runtime]
    R --> B[共享黑板 / 任务 / Artifact / Event]
    R --> C[上下文与知识服务]
    C --> M[(MySQL / Redis)]
    C --> V[(Chroma + BM25)]
    H --> T[(报告与 Trace)]
    H --> G[模型流式生成]
    G --> U
    G --> S[保存完整回复 / 派发工具计划]
    S --> Q[(数据库工具队列)]
    Q --> W[后台 Worker]
    W --> O[Excel / 个案 / 邮件预警]
    A[管理端] --> API
    API --> T
    API --> Q
```

请求流程：鉴权与会话解析 → 脱敏 → 黑板协作 → 保存报告与 Trace → 流式生成 → 保存助手消息 → 派发后台任务。角色协作在单进程内顺序执行，后台工具由线程池消费。

架构细节、模块职责、RAG 入库与检索流程见 [架构与数据流](docs/architecture.md)。

## 技术栈

| 层次 | 技术 | 用途 |
| --- | --- | --- |
| 接口与页面 | FastAPI、Uvicorn、原生 HTML / CSS / JavaScript、SSE | 学生对话与管理后台 |
| 模型接入 | HTTPX、Ollama / OpenAI-compatible / Mock Provider | 角色调用、生成、Embeddings 与离线 Judge |
| 编排与上下文 | 自定义 Runtime、黑板、pydantic-settings | 角色协作、预算、配置与上下文组织 |
| 数据存储 | SQLAlchemy、MySQL、Redis、Chroma | 业务记录、近期缓存及向量索引 |
| 检索与文档 | BM25、本地规则重排、pypdf | 混合检索与文本提取 |
| 工具 | MCP Python SDK、openpyxl、smtplib | 工具服务、Excel 台账和邮件预警 |
| 工程 | Docker Compose、unittest、GitHub Actions | 环境编排、回归测试与自动检查 |

具体依赖见 [requirements.txt](requirements.txt)。

## 快速运行

本地调试可以先使用 Mock 模式，不需要配置模型服务。Windows PowerShell：

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\scripts\run-local.ps1 -AIProvider mock
```

打开 `http://127.0.0.1:8080`。首次启动空数据库会初始化两组本地演示账号：

| 角色 | 账号 | 密码 | 用途 |
| --- | --- | --- | --- |
| 学生 | `student` | `student123` | 聊天、继续历史会话 |
| 管理员 | `admin` | `admin123` | 报告、个案、预警、任务、Trace、知识库 |

该模式使用 SQLite 和本地检索，模型回复由 Mock Provider 返回。接入真实模型、配置向量检索和 SMTP 的步骤见 [开发与运行](docs/development.md)。

也可以配置模型服务后，通过 Docker 启动应用、MySQL 和 Redis：

```bash
docker compose up -d --build mysql redis app
```

服务端口、数据卷和环境变量见 [Docker 配置说明](docs/development.md#docker-compose)。

## 目录结构

```text
app/
├── agents/        # Harness、Runtime、黑板、角色与协调器
├── api/           # HTTP 路由与 SSE 入口
├── core/          # 配置、数据库、鉴权、初始化
├── models/        # SQLAlchemy 实体
├── schemas/       # 请求、响应与模型消息 DTO
├── services/      # 模型、记忆、检索、工具、报告与 Trace
├── knowledge/     # 11 份内置知识文档
├── mcp_tools/     # stdio MCP Server
├── static/        # 学生端与管理端
├── evaluation/    # 生成质量数据与 Judge 公共实现
├── rag_eval/      # 60 条检索评测用例与入口
├── risk_eval/     # 100 条风险分类用例与入口
├── answer_eval/   # 回答质量评测入口
├── agent_eval/    # 多 Agent / 单 Agent 对照入口
└── harness/       # 隔离工程验证入口
skills/            # 7 个场景 Skill
scripts/           # 本地运行、模型服务等脚本
tests/             # unittest 回归测试
docs/              # 架构、运行和评测说明
```

运行时生成的聊天数据库、Chroma 索引、Excel、模型权重和测试报告不纳入源码仓库。

## 测试与评测

```bash
python -m unittest discover -s tests
```

内置评测集包括 60 条检索用例、100 条风险分类用例，以及 30 条回复质量用例。回复质量评测和多 Agent 对照使用同一份合成数据，评分由独立配置的 Judge 模型完成。评测报告默认保存在 `target/`。

各项评测的运行命令、数据集和指标计算方式见 [测试与评测](docs/testing.md)。

## 开发文档

- [架构与数据流](docs/architecture.md)：模块分工、角色协作、上下文、RAG 和后台任务。
- [开发与运行](docs/development.md)：本地启动、Docker、模型接入、SMTP 和常见问题。
- [测试与评测](docs/testing.md)：回归测试、数据集、指标和评测命令。
