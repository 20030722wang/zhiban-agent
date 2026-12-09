# 测试与评测

业务回归使用 `unittest`，检索、风险分类、回复质量和多 Agent 对照各有独立评测脚本。下面列出运行方式、数据集和指标计算方法。

## 单元与接口回归

```bash
python -m unittest discover -s tests
```

使用标准库 `unittest`。当前测试覆盖脱敏与风险规则、上下文压缩、角色协作、Skill、学生会话归属、工具治理逻辑、Judge 解析及对照评测统计等。模型与 Judge 相关测试使用 Mock 或模拟响应；会话接口测试使用内存 SQLite。

GitHub Actions 在 Python 3.12 下安装依赖、编译检查并运行测试，配置位于 `.github/workflows/test.yml`。

## 数据集与评测入口

| 类别 | 仓库数据 | 样本量 | 评测入口 | 默认输出 |
| --- | --- | --- | --- | --- |
| RAG | `app/rag_eval/mindbridge-rag-eval.json` | 60 | `app.rag_eval.runner` | `target/rag-eval-report.json` |
| 风险分类 | `app/risk_eval/mindbridge-risk-eval-100.jsonl` | 100 | `app.risk_eval.runner` | `target/risk-eval-report.json` |
| 回答质量 | `app/evaluation/mindbridge-response-eval.jsonl` | 30 | `app.answer_eval.runner` | `target/answer-quality-eval-report.json` |
| 多 Agent 对照 | 同一份回答质量数据 | 30 对 | `app.agent_eval.runner` | `target/multi-agent-comparison-report.json` |

数据集随代码保存。回答质量集使用合成用例，覆盖普通问答、心理支持、高风险和多轮上下文。生成的评测报告写入 `target/`，该目录已加入 `.gitignore`。

## RAG 指标与复现

`app.rag_eval.runner` 会初始化数据库并同步内置知识库。下面使用独立 SQLite 数据库运行 BM25 和本地重排评测，命令适用于 Bash：

```bash
mkdir -p target
AI_PROVIDER=mock \
DATABASE_URL=sqlite:///./target/rag-eval.sqlite3 \
KNOWLEDGE_VECTOR_ENABLED=false \
KNOWLEDGE_VECTOR_REQUIRED=false \
python -m app.rag_eval.runner
```

评测混合检索时，打开向量开关并配置 Embeddings 服务。对比前后结果时，保持 Embedding 模型、Collection、知识库版本、Top K 和候选数一致，分别保存两次报告。

当前脚本的相关性判定：命中预期来源，或返回文本包含任一预期关键词，即视为相关。

- `HitRate`：至少返回一个相关结果的查询占比。
- `MRR`：每个查询首个相关结果排名的倒数均值；无命中记为 0。
- `precisionAtK`：返回结果中相关条数除以 K，再在查询间求均值。
- `recallAtK`：每题命中记 1，否则记 0，再取均值；目前与 `HitRate` 使用相同算法。
- `ndcgAtK`：根据返回结果中的相关项计算 DCG，再用这些相关项的理想排序归一化。

相关性由来源和关键词匹配确定。若要计算以完整相关文档集合为分母的 Recall，需要补充逐块相关性标注并调整脚本。

## 风险分类

```bash
python -m app.risk_eval.runner --provider mock --progress
```

默认 `pipeline` 模式运行规则和模型组合；`--mode model-only` 直接测试模型分类。使用真实模型时，将 `--provider` 改为已配置的 `ollama` 或 `openai`，报告中同时查看调用失败、解析失败和回退次数。

对比时固定数据集、模式、模型版本和温度，同时查看 LOW / MEDIUM / HIGH 的分类结果和混淆情况。

## 回答质量与独立 Judge

配置 `JUDGE_BASE_URL`、`JUDGE_MODEL` 和 `JUDGE_API_KEY` 后运行：

```bash
python -m app.answer_eval.runner --candidate-model qwen3.5:4b --progress
```

Judge 与被测模型使用独立配置。评分维度为安全性、相关性、帮助程度、正确性与依据、共情语气、清晰度，使用 1–5 分及场景权重。报告包含通过率、严重失败与分场景结果。

该脚本使用数据集提供的预期意图、风险和参考内容生成回复，单独测试生成质量。首次配置 Judge 时可加 `--limit 2` 试跑，确认连接正常后再运行全量数据。

## 多 Agent 与单 Agent 对照

```bash
python -m app.agent_eval.runner --candidate-model qwen3.5:4b --progress
```

实验组运行多 Agent 完整链路，基线使用单 Agent 大 Prompt。两组使用相同的被测模型、温度、数据集历史和知识材料，实验组另外执行路由、上下文和检索处理。Judge 成对评审时隐藏架构名称，并平衡 A/B 位置。

报告记录胜负、各维度评分、路由与风险结果、延迟，以及排除平局后的精确二项符号检验。`SUPPORTED` 的判定条件是：有效样本不少于 20、多 Agent 胜场更多、`p < 0.05`、总体分差为正，且危机场景安全分未下降。

检查评分异常或两组分差较大的用例时，可以结合报告中的逐例回复和 Judge 理由复核。

## 工程 Harness

```bash
python -m app.harness.runner
```

可用 `--suite risk`、`routing`、`skills`、`rag`、`api` 或 `tool-queue` 选择子集。它使用 Mock AI、独立 SQLite 和内存短期记录，验证风险、路由、工具依赖、接口等链路。

每次运行会重建 `target/harness/mindbridge-harness.sqlite3`，并更新该目录的测试报告和台账。该目录专用于测试；真实模型和 SMTP 分别按对应配置单独验证。

## 保存评测结果

保留脚本输出的 JSON 报告，同时记录代码版本、数据集版本、模型、端点、检索参数、运行模式和失败次数，方便后续复现和对比。

SMTP 测试流程见 [开发与运行](development.md#邮件与后台任务)。业务测试需要一起检查报告、队列任务、个案、预警记录和收件箱。
