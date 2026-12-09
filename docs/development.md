# 开发与运行

所有命令从仓库根目录执行。Docker 镜像使用 Python 3.12；本地开发建议使用独立的 Python 3.12 虚拟环境。依赖版本见 `requirements.txt`。

## 配置原则

配置由 `app/core/config.py` 中的 `Settings` 统一读取，支持环境变量和项目根目录 `.env`。环境变量优先于 `.env`，修改后需要重启应用进程。

- `.env.example` 是配置示例，真实密钥只保存在本地 `.env` 或运行环境。
- `.env.example` 包含本地 Ollama / 向量服务的组合示例，复制后应按下面选定的模式调整地址和开关。
- `mindbridge` 是当前数据库名和部分代码标识，启动命令不依赖仓库目录的名字。
- Docker Compose 只显式传入文件中列出的环境变量；在 `.env` 增加其他 `Settings` 字段不会自动传入容器。容器内的数据库和 Redis 地址由 Compose 指定。

## 本地 Mock 模式

用于检查页面、接口与业务链路，不需要下载模型，也不代表真实模型效果。Windows PowerShell：

```powershell
python -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
# 首次创建配置文件；已有 .env 时保留原文件。
Copy-Item .env.example .env
```

将本地 `.env` 调整为：

```dotenv
AI_PROVIDER=mock
DATABASE_URL=sqlite:///./data/mindbridge-local.sqlite3
KNOWLEDGE_VECTOR_ENABLED=false
KNOWLEDGE_VECTOR_REQUIRED=false
ALERT_EMAIL_DELIVERY_MODE=log
```

启动：

```powershell
.\scripts\run-local.ps1 -AIProvider mock
```

脚本会创建 `data/`，使用 SQLite，并为 Mock 模式关闭向量检索。Redis 不可用时近期缓存会停用，历史读取使用数据库回退。页面位于 `http://127.0.0.1:8080`。

首次启动空账号表时会初始化演示账号：学生 `student / student123`、管理员 `admin / admin123`。学生端用于聊天和历史记录，管理端用于报告、个案、预警、任务和 Trace。

Linux / macOS 可用相同虚拟环境与配置，再执行：

```bash
mkdir -p data
AI_PROVIDER=mock python -m uvicorn app.main:app --host 127.0.0.1 --port 8080
```

## Docker Compose

Compose 提供 MySQL、Redis、应用，以及可选的 Ollama。端口与持久化位置：

| 服务 | 容器端口 | 本机端口 | 持久化 |
| --- | --- | --- | --- |
| 应用 | 8080 | 8080 | `./data` 挂载到 `/app/data` |
| MySQL | 3306 | 13306 | `mysql-data` 卷 |
| Redis | 6379 | 16379 | `redis-data` 卷 |
| Ollama，可选 | 11434 | 11434 | `ollama-data` 卷或配置的目录 |

### 使用外部模型 API

将 `.env` 中 `AI_PROVIDER` 设置为 `openai`，配置 `OPENAI_BASE_URL`、`OPENAI_API_KEY` 和服务实际支持的 `OPENAI_MODEL`。这些字段用于 OpenAI-compatible 协议，不限定模型厂商。

向量检索同样使用 `OPENAI_BASE_URL`、`OPENAI_API_KEY` 调用 `/embeddings`，模型由 `OPENAI_EMBEDDING_MODEL` 指定。确认所选端点支持 Embeddings；只支持聊天的端点无法直接提供本项目的向量能力。暂不配置向量服务时，将 `KNOWLEDGE_VECTOR_ENABLED=false` 和 `KNOWLEDGE_VECTOR_REQUIRED=false`，使用本地检索。

```bash
docker compose up -d --build mysql redis app
docker compose ps
docker compose logs --tail 100 app
```

### 使用 Windows 本机 Ollama

本机 Ollama 运行在 11434 端口，并需要允许应用容器访问。示例模型：

```bash
ollama pull qwen3.5:4b
ollama pull qwen3-embedding:0.6b
```

Docker 应用配置：

```dotenv
AI_PROVIDER=ollama
OLLAMA_BASE_URL=http://host.docker.internal:11434
OLLAMA_MODEL=qwen3.5:4b
OPENAI_BASE_URL=http://host.docker.internal:11434/v1
OPENAI_API_KEY=ollama
OPENAI_EMBEDDING_MODEL=qwen3-embedding:0.6b
KNOWLEDGE_VECTOR_ENABLED=true
KNOWLEDGE_VECTOR_REQUIRED=true
CHROMA_COLLECTION_NAME=mindbridge_knowledge_qwen3_06b
EMBEDDING_TIMEOUT_SECONDS=120
```

`ollama` 是本地兼容接口的占位值，不是云服务密钥。聊天与 Embeddings 使用不同模型。`host.docker.internal` 用于 Docker Desktop 容器访问宿主机；应用直接在本机运行时换成 `localhost`。Linux Docker 环境需另行配置宿主机访问地址。

### 使用 Compose 中的 Ollama

本模式在 `.env` 中使用容器服务名：`OLLAMA_BASE_URL=http://ollama:11434`，向量接口为 `OPENAI_BASE_URL=http://ollama:11434/v1`。其余模型和向量设置同上。

```bash
docker compose --profile local-model up -d ollama
docker compose exec ollama ollama pull qwen3.5:4b
docker compose exec ollama ollama pull qwen3-embedding:0.6b
docker compose up -d --build mysql redis app
```

现有 Ollama 服务配置了 `gpus: all`，需要主机及容器运行环境支持对应 GPU。CPU 环境不能直接照用该配置，可使用本机 Ollama 或外部 API。模型权重不包含在仓库内。

## 验证服务与知识库

```bash
curl http://127.0.0.1:8080/actuator/health
curl -u student:student123 http://127.0.0.1:8080/api/agent/status
curl -u admin:admin123 http://127.0.0.1:8080/api/admin/knowledge/status
```

健康接口只返回应用存活状态；模型状态接口主要展示配置。真实可用性还需要完成一次聊天和一次检索。

应用启动时同步内置知识文档。向量模式应检查 `vectorAvailable`、`vectorChunks` 和 `databaseChunks`，必要时由管理员重建索引：

```bash
curl -u admin:admin123 -X POST http://127.0.0.1:8080/api/admin/knowledge/rebuild-vector
curl -u admin:admin123 -X POST http://127.0.0.1:8080/api/admin/knowledge/backup
```

更换 Embedding 模型后应使用新 Collection 并重建索引。首次加载本地模型可能较慢，正式使用前可预热一次。

流式请求示例（Bash；PowerShell 可使用 `curl.exe` 并按本机 Shell 调整 JSON 引号）：

```bash
curl -N -u student:student123 \
  -H 'Content-Type: application/json' \
  -d '{"message":"最近考试压力比较大，如何安排复习和休息？"}' \
  http://127.0.0.1:8080/api/chat/stream
```

后续请求携带返回的 `sessionId` 即可继续该会话。SSE 类型为 `meta`、`token`、`done`。

## 邮件与后台任务

默认 `TOOL_QUEUE_ENABLED=true`，预警使用 `ALERT_EMAIL_DELIVERY_MODE=log`：记录预警结果，不发送邮件。启用实际 SMTP 需要设置：

```dotenv
ALERT_EMAIL_DELIVERY_MODE=smtp
SMTP_HOST=smtp.example.com
SMTP_PORT=587
SMTP_USERNAME=your-account@example.com
SMTP_PASSWORD=replace-with-smtp-authorization-code
SMTP_USE_TLS=true
SMTP_USE_SSL=false
SMTP_TIMEOUT_SECONDS=10
ALERT_EMAIL_FROM=your-account@example.com
ALERT_EMAIL_TO=recipient@example.com
ALERT_EMAIL_SUBJECT_PREFIX=[知伴 高风险预警]
```

587 通常使用 STARTTLS；若邮件服务要求 465 隐式 TLS，使用对应端口并设置 `SMTP_USE_SSL=true`、`SMTP_USE_TLS=false`。具体参数以邮件服务配置为准。SMTP 授权码与登录密码可能不同。

Compose 已传入这些字段。修改后重新创建应用容器：

```bash
docker compose up -d --no-deps --force-recreate app
```

用新会话完成一次测试后，管理员检查 `/api/admin/reports`、`/api/admin/tool-jobs`、`/api/admin/cases` 和 `/api/admin/alerts`，再检查收件箱。邮箱连通性测试只能证明发送通道可用，完整验收还要核对报告、任务依赖与预警记录。

日志模式也会保存成功状态；相同报告已有成功预警时，切换到 SMTP 后不会自动重发。缺少 SMTP 配置或发送失败会记录失败，队列按重试策略处理。

## MCP 与 Skill

MCP 服务通过 stdio 运行，供 MCP Client 启动，不是 HTTP 服务：

```bash
python -m app.mcp_tools.server
```

工具包括 `mindbridge_excel_report`、`mindbridge_case_create`、`mindbridge_alert_send`、`mindbridge_alert_ack`、`mindbridge_case_note_add`、`mindbridge_alert_notify`。默认队列路径直接复用工具实现；只有关闭队列后的报告后处理走 stdio MCP 路径。

7 个场景 Skill 位于 `skills/*/SKILL.md`，覆盖基础支持、高风险安全计划、焦虑稳定、睡眠、学业压力、转介和个案交接。它们由应用读取为角色提示约束或模板，不是操作系统权限隔离机制。

## 常见排查

| 现象 | 检查方向 |
| --- | --- |
| 页面可打开，聊天失败 | 模型端点、模型是否已下载、容器与宿主机地址、应用日志 |
| 严格向量模式启动失败 | `/embeddings` 支持情况、模型名、Chroma 目录和向量配置 |
| 已有报告但没有预警 | 是否高风险、流是否正常结束、任务是否入队、个案依赖及 SMTP 结果 |
| 学生端看不到个案或预警 | 使用管理员账号查看后台；学生端不展示后台处理信息 |
| 修改 `.env` 后容器仍用旧值 | 检查 Compose 是否传入该字段，并重新创建应用容器 |
| Windows 虚拟环境报 SSL DLL 错误 | 用干净的 Python 安装重新建立虚拟环境，避免混用 Python / OpenSSL 目录；也可在项目镜像中运行验证 |

## 部署边界

当前 Compose 面向本地开发，包含公开的演示账号、固定数据库凭据及宿主机数据库端口映射。公网运行前需要替换演示凭据、限制数据库与 Redis 的网络访问、为 Basic Auth 配置 HTTPS，并使用隔离的演示数据。现有配置不能直接当作生产部署方案。

`data/`、`.env`、模型权重和生成报告不纳入 Git；备份时分别处理数据库、Chroma 索引和必要配置，避免把真实聊天内容或邮件凭据放入源码仓库。
