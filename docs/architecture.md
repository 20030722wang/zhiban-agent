# 架构与数据流

知伴将一轮请求分为业务 Harness、多角色协作、回复生成和后台工具任务四部分。角色之间通过本轮共享黑板交换结构化结果，数据库保存会话、报告和执行轨迹。

## 模块边界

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

**当前边界：** 后台任务入队发生在模型流结束之后。若流式生成异常或生成器提前关闭，可能已经有报告，却还没有工具任务。报告保存、流式回复和工具入队没有构成一个原子事务。

## 多角色如何协作

| 角色 | 输入 | 输出 |
| --- | --- | --- |
| `UnderstandingAgent` | 当前输入与黑板信息 | `CHAT / CONSULT / RISK` 意图 Artifact |
| `SafetyAgent` | 用户输入、风险信息或候选回复方案 | 风险评估、安全覆盖事件、与候选方案关联的审查结果 |
| `ContextAgent` | 历史消息、当前意图和风险 | 摘要、模型历史、知识检索结果与 Skill 约束 |
| `ResponseAgent` | 意图、风险、上下文和必要的修订意见 | `response_proposal`，包含回复生成方案及模型消息 |
| `CoordinatorAgent` | 当前任务与已有 Artifact | 根任务与协调决策；调度、预算和采纳检查由协调器执行 |

协调器先按能力筛选候选角色，再结合任务优先级和认领置信度选择执行者。每轮执行后检查还缺哪些结果，必要时补充上下文、审查或修订任务。执行过程是单进程内的顺序调度；黑板消息和认领机制没有使用外部消息中间件，也没有实现分布式抢占。

默认协作上限为 8 轮，每轮最多认领 4 个任务，每个角色最多认领 3 次。正常采纳路径要求审查结果关联当前候选方案，并达到最低置信度 0.6。预算耗尽时 Runtime 还存在使用最近候选方案或构造兜底消息的分支，因此不能将正常采纳条件描述为覆盖所有异常出口的强安全保证。

`ResponseAgent` 的方案审查发生在最终流式生成之前；方案通过审查不等于最终生成的每个字符都经过二次审查。

## 上下文与记忆

信息分为三个用途：

- **完整记录：** MySQL 保存学生与助手消息，供会话查询与追溯。
- **近期窗口：** Redis 按会话保存最近消息，默认最多 40 条，TTL 为 86400 秒；缓存缺失时从 MySQL 取最近消息并回填。
- **本轮模型视图：** 历史过长时保留近期原文，并用规则摘要压缩较早内容；`ContextAgent` 另外根据最近历史和当前输入请求模型生成记忆要点，失败时使用规则摘要。

规则压缩的默认近期保留量为 8 条消息，摘要默认上限为 500 字符。这些限制主要按消息数和字符数实现，没有提供精确 Token 计量或可任意延长的上下文保证。

咨询和风险场景会结合摘要与当前输入进行模型查询改写，再检索知识库；失败时回退到截短的原始输入。角色私有记忆使用独立 Redis Key，与学生会话窗口分开。

本轮摘要、模型消息和协作信息写入 Trace，用于检查当时使用了什么上下文。当前没有自动将历史 Trace 摘要读回作为跨会话长期记忆，也没有实现聊天历史的向量化召回。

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

默认知识库包含 11 份校园心理支持主题文档。应用启动时同步内置来源；默认文档变化后，启动同步会更新该来源的分块。当前切块是字符滑窗，没有实现 Markdown 表格结构解析或基于标题的语义切分。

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

候选数默认 16，向量与 BM25 权重默认 0.65 / 0.35。本地重排结合基础分、关键词覆盖和短语匹配，没有调用 BGE-reranker 或 Cross-Encoder。

`KNOWLEDGE_VECTOR_REQUIRED=false` 时允许向量链路失败后回退到本地检索；为 `true` 时，向量初始化或调用失败会抛出错误。向量模型变化后应使用匹配的新 Collection 并重建索引，避免混用不同向量空间。

## 报告与后台任务

需要报告的请求会生成 `psychological_reports`，再按风险建立工具计划：

```text
报告 → EXCEL_REPORT
中 / 高风险报告 → CASE_CREATE
高风险报告 → CASE_CREATE 成功后执行 ALERT_SEND
```

队列任务经历 `PENDING → RUNNING → SUCCESS`；失败会延迟重试，达到上限后进入 `DEAD` 并保存死信。默认最多尝试 3 次，重试延迟随尝试次数增加。Worker 启动时会把遗留的 `RUNNING` 任务恢复为待执行。

Excel 默认一个工作线程，写文件时使用进程内锁；邮件默认两个工作线程，默认每分钟最多 30 次的限流也在进程内维护。报告编号、已成功记录查询和个案唯一约束减少重复处理，但数据库提交与外部文件、SMTP 发送没有共同事务，不保证外部副作用严格只发生一次。当前运行方式以单应用实例为主。

默认开启工具队列，由 Worker 直接复用 `ToolOrchestrationService`。关闭队列后，Harness 使用 MCP Client 通过 stdio 启动 MCP Server，调用同一套业务工具。不能将默认队列路径描述为每次都经 MCP 传输。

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
| 工具审计 | `tool_audit_records` | 审计模型及相关查询；不代表所有工具入口已统一接入 |
| 近期与角色记忆 | Redis | 有 TTL 的会话窗口与角色私有记录 |
| 向量与快照 | 本地 Chroma、`data/chroma-snapshots/` | 语义召回与索引备份 |

SQLite 用于本地演示和隔离测试，不能据此推断 MySQL 并发、锁和生产负载表现。Trace 是业务执行记录，没有实现通用 Checkpoint 恢复或断线事件全量重放协议。
