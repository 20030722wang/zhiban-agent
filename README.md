# 知伴 · 校园多智能体助手

知伴是一个面向校园日常对话、心理支持知识检索和风险提示的多智能体应用。学生通过聊天获得回应，管理员在后台查看心理支持报告、风险个案、预警和执行轨迹。

项目使用 Python / FastAPI 实现业务 Harness，以事件驱动黑板组织多个角色协作，结合分层上下文、混合检索和后台工具队列，将对话与后续处理连接起来。系统定位于支持与转介，不承担诊断或治疗决策。

## 功能概览

| 能力 | 实现方式 |
| --- | --- |
| 多角色协作 | 理解、安全、上下文、回复与协调角色，通过任务认领和黑板 Artifact 交换信息 |
| 业务 Harness | 统一处理输入脱敏、会话归属、Runtime 调用、报告、工具计划和 Trace |
| 上下文管理 | MySQL 完整消息、Redis 近期窗口、规则压缩与模型摘要，按需构造本轮输入 |
| 知识增强 | Chroma 向量召回 + BM25、分数融合、本地规则重排和相邻块扩展 |
| 流式对话 | SSE 输出消息增量，保存完整回复并支持历史会话查询 |
| 风险后处理 | 风险规则与模型评估，生成报告，后台处理 Excel 台账、个案及 SMTP / 日志预警 |
| 工具与场景约束 | stdio MCP 工具通路，7 个标准 Skill 文件用于场景提示与交接模板 |
| 调试与评测 | 管理端 Trace、任务和死信查询，独立检索 / 风险 / 生成 / 多 Agent 对照评测入口 |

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

一次请求的主线是：鉴权与会话解析 → 脱敏 → 黑板协作 → 保存报告与 Trace → 流式生成 → 保存助手消息 → 派发后台任务。角色在单进程内按任务和优先级顺序执行，后台工具使用线程池；两者是不同的执行机制。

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

先用 Mock 模式检查页面与业务链路，无需模型服务。Windows PowerShell：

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

脚本创建 SQLite 本地数据库并关闭向量检索；Mock 输出仅用于流程验证。真实模型、MySQL / Redis、Docker、本地 Ollama、向量索引和 SMTP 配置见 [开发与运行](docs/development.md)。

已配置模型后，Docker 启动应用、MySQL 和 Redis：

```bash
docker compose up -d --build mysql redis app
```

现有 Compose 面向本地开发。公网部署前需要替换演示凭据、隔离数据库及 Redis 网络并配置 HTTPS；不要直接公开本地数据目录。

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

仓库提供 60 条检索用例、100 条风险分类用例，以及 30 条用于回答质量与多 Agent 对照的合成用例。检索、分类、生成质量分别统计；模型、数据和运行模式变化后的结果应重新生成报告。

复现命令、指标定义、Judge 使用方式和工程 Harness 的运行副作用见 [测试与评测](docs/testing.md)。本仓库不把 Mock 结果、检索命中率或单次 Judge 分数作为线上回答效果的证明。

## 实现范围

当前已实现会话权限检查、黑板协作、上下文聚合、混合检索、流式回复、报告与异步工具处理。设计与实现边界一并记录在 [架构与数据流](docs/architecture.md)：

- 历史摘要用于本轮输入和 Trace，尚未形成跨会话长期记忆召回。
- 协作采用顺序调度，尚未实现分布式角色执行和通用 Checkpoint 恢复。
- 工具在回复流正常结束后派发，流中断到任务入队之间仍有故障窗口。
- 外部邮件和文件写入不具备严格 exactly-once 保证。

后续改进围绕这些明确边界展开，验证方法与实际效果随对应实现记录。
