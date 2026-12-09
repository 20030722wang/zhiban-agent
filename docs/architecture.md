# 架构与数据流

请求从 `ChatService` 进入 Harness，再调用多角色 Runtime。协作结果交给模型生成回复，报告和 Trace 写入数据库，台账、个案和预警交给后台任务处理。

## 模块分工

| 模块 | 入口 | 职责 |
| --- | --- | --- |
| HTTP 与页面 | `app/api/routes.py`、`app/static/` | Basic Auth、角色检查、学生会话、管理接口、SSE |
| 业务 Harness | `app/agents/harness.py` | 输入脱敏、会话归属校验、调用 Runtime、消息与报告持久化、工具计划、Trace |
| 协作 Runtime | `app/agents/event_driven_runtime.py` | 组装角色服务、创建黑板、执行协调器、整理协作结果 |
| 协调器 | `app/agents/coordinator.py` | 派生缺失任务、选择认领者、管理轮次和采纳条件 |
| 黑板与角色 | `app/agents/events.py`、`autonomous.py`、`registry.py` | Task、Artifact、Event、角色能力、消息与角色行为 |
| 模型客户端 | `app/services/ai.py`、`agent_models.py` | Mock / Ollama / OpenAI-compatible 接入及角色模型配置 |
| 上下文 | `app/services/memory.py`、`autonomous.py` 中的 `ContextAgent` | 近期消息、规则压缩、模型摘要、查询改写与知识聚合 |
| 知识检索 | `app/services/knowledge.py`、`vector_store.py` | 文档入库、分块、向量索引、BM25、融合、重排和相邻块扩展 |
| 后台工具 | `app/services/tool_queue.py`、`tools.py` | 队列消费、依赖、重试、死信、Excel、个案和预警 |
| MCP 与 Skill | `app/mcp_tools/server.py`、`app/services/mcp_client.py`、`skills.py` | stdio 工具服务、客户端和场景约束加载 |
| 持久化与查询 | `app/models/entities.py`、`app/services/report.py`、`trace.py` | ORM 实体、后台查询、协作轨迹记录 |

## 一次请求如何执行

1. `POST /api/chat/stream` 校验账号。管理员不能发起学生对话，已有会话必须属于当前学生。
2. `ChatService` 调用 Harness。Harness 去除输入首尾空白，构造脱敏后的模型输入，查找或创建会话。
3. Runtime 创建本轮黑板。协调器围绕意图、风险、上下文、回复方案和安全审查派生任务；角色认领任务后提交 Artifact 和消息。
4. Runtime 将协作结果转成回复生成所需的消息列表。Harness 保存用户消息、需要的心理支持报告、Trace 和后续工具计划。
5. `ChatService` 调用模型流式生成回复，向客户端依次发送 `meta`、多个 `token` 和结束时的 `done` 事件。
6. 流式生成正常结束后，保存完整助手消息，再派发工具计划。开启队列时只完成入队，实际工具由 Worker 执行。

报告保存和工具入队分开执行。流式生成异常或生成器提前关闭时，可能出现报告已保存、任务未入队的情况。排查这类问题时，需要同时检查报告记录和 `tool_jobs`。

## 多角色如何协作

| 角色 | 输入 | 输出 |
| --- | --- | --- |
| `UnderstandingAgent` | 当前输入与黑板信息 | `CHAT / CONSULT / RISK` 意图 Artifact |
| `SafetyAgent` | 用户输入、风险信息或候选回复方案 | 风险评估、安全覆盖事件、与候选方案关联的审查结果 |
| `ContextAgent` | 历史消息、当前意图和风险 | 摘要、模型历史、知识检索结果与 Skill 约束 |
| `ResponseAgent` | 意图、风险、上下文和必要的修订意见 | `response_proposal`，包含回复生成方案及模型消息 |
| `CoordinatorAgent` | 当前任务与已有 Artifact | 根任务与协调决策；调度、预算和采纳检查由协调器执行 |

协调器先按能力筛选候选角色，再结合任务优先级和认领置信度选择执行者。每轮执行后检查还缺哪些结果，按需补充上下文、审查或修订任务。角色在单进程内顺序执行，任务、消息和 Artifact 都保存在本轮黑板中。

默认最多协作 8 轮，每轮最多认领 4 个任务，每个角色最多认领 3 次。采纳时检查安全审查是否对应当前候选方案，最低置信度为 0.6。预算耗尽后，Runtime 优先使用最近的回复方案；没有方案时构造兜底消息。

安全审查检查的是 `ResponseAgent` 提交的回复方案。最终回复在方案确定后由模型流式生成，流式文本没有再经过逐段审查。

## 上下文与记忆

上下文处理分为三层：

- **完整记录：** MySQL 保存学生与助手消息，供会话查询与追溯。
- **近期窗口：** Redis 按会话保存最近消息，默认最多 40 条，TTL 为 86400 秒；缓存缺失时从 MySQL 取最近消息并回填。
- **本轮模型视图：** 历史过长时保留近期原文，并用规则摘要压缩较早内容；`ContextAgent` 另外根据最近历史和当前输入请求模型生成记忆要点，失败时使用规则摘要。

规则压缩默认保留最近 8 条消息，摘要上限为 500 字符。输入裁剪按消息数和字符数控制，未接入 Tokenizer 计量。

咨询和风险场景会结合摘要与当前输入进行模型查询改写，再检索知识库；失败时回退到截短的原始输入。角色私有记忆使用独立 Redis Key，与学生会话窗口分开。

本轮摘要、模型消息和协作信息写入 Trace，方便排查上下文问题。下一轮的历史仍从 Redis 或 MySQL 读取；Trace 摘要暂不参与长期记忆召回。

## RAG 数据流

### 文档入库

```text
内置 Markdown / 管理员文本或文件上传
  → 读取文本（PDF 使用 pypdf）
  → 按字符滑窗切块（默认 512 字符，重叠 64 字符）
  → MySQL 保存来源、块序号、原文
  → Embeddings 接口生成向量
  → Chroma 持久化索引
```

内置知识库包含 11 份校园心理支持文档。应用启动时同步这些来源，文件内容变化后重新生成对应分块。文本按字符滑窗切分，表格和标题按普通文本处理。

### 在线检索

```text
当前问题 + 上下文摘要
  → 查询改写
  → Chroma 语义召回 + BM25 关键词召回
  → 候选去重、两路分数归一化和加权融合
  → 本地规则重排
  → 默认返回 Top 4，并扩展最佳结果的相邻上下文
  → 写入回复生成消息
```

候选数默认 16，向量与 BM25 权重默认 0.65 / 0.35。重排在本地计算，综合召回分数、关键词覆盖和短语匹配，具体公式见 `knowledge.py` 中的 `rerank_score`。

`KNOWLEDGE_VECTOR_REQUIRED=false` 时允许向量链路失败后回退到本地检索；为 `true` 时，向量初始化或调用失败会抛出错误。向量模型变化后应使用匹配的新 Collection 并重建索引，避免混用不同向量空间。

## 报告与后台任务

需要报告的请求会生成 `psychological_reports`，再按风险建立工具计划：

```text
报告 → EXCEL_REPORT
中 / 高风险报告 → CASE_CREATE
高风险报告 → CASE_CREATE 成功后执行 ALERT_SEND
```

队列任务经历 `PENDING → RUNNING → SUCCESS`；失败会延迟重试，达到上限后进入 `DEAD` 并保存死信。默认最多尝试 3 次，重试延迟随尝试次数增加。Worker 启动时会把遗留的 `RUNNING` 任务恢复为待执行。

Excel 默认使用一个工作线程，写文件时加进程内锁；邮件使用两个工作线程，每分钟最多发送 30 次。锁和限流状态都在进程内维护，当前按单应用实例运行。

重复任务通过报告编号、成功记录查询和个案唯一约束处理。如果进程在邮件发出或文件写入后、数据库提交前退出，重试仍可能重复执行这一步。

默认开启工具队列，Worker 直接调用 `ToolOrchestrationService`。关闭队列后，Harness 使用 MCP Client 通过 stdio 启动 MCP Server，再调用同一套业务工具。

## 持久化设计

| 数据 | 存储位置 | 用途 |
| --- | --- | --- |
| 账号与角色 | MySQL `user_accounts` | 登录与学生 / 管理员权限 |
| 会话与消息 | `chat_sessions`、`chat_messages` | 完整对话与会话归属 |
| 知识分块 | `knowledge_chunks` | 文档来源、分块原文与向量缓存 |
| 心理支持报告 | `psychological_reports` | 意图、情绪、风险及摘要 |
| 个案与跟进 | `risk_cases`、`case_notes` | 个案状态及跟进记录 |
| 工具结果 | `excel_records`、`alert_records` | 台账及预警结果 |
| 队列与死信 | `tool_jobs`、`dead_letter_records` | 任务依赖、重试及故障记录 |
| 协作轨迹 | `agent_run_traces` | 输入、摘要、步骤、召回与回复消息 |
| 工具审计 | `tool_audit_records` | 保存经过治理模块的调用记录，部分工具入口尚未接入 |
| 近期与角色记忆 | Redis | 有 TTL 的会话窗口与角色私有记录 |
| 向量与快照 | 本地 Chroma、`data/chroma-snapshots/` | 语义召回与索引备份 |

本地调试和隔离测试使用 SQLite，Docker 环境使用 MySQL。Trace 用于查询和排查执行过程，暂不支持从某个步骤恢复运行或重放断线期间的事件。
