# 测试与评测

测试分为业务回归、检索评测、风险分类、生成质量和多 Agent 对照。各类结果回答的问题不同，不能把检索命中率当成回答正确率，也不能把 Mock 回归当成真实模型评测。

## 单元与接口回归

```bash
python -m unittest discover -s tests
```

使用标准库 `unittest`。当前测试覆盖脱敏与风险规则、上下文压缩、角色协作、Skill、学生会话归属、工具治理逻辑、Judge 解析及对照评测统计等。模型与 Judge 相关测试使用 Mock 或模拟响应；会话接口测试使用内存 SQLite。

仓库已有 GitHub Actions 工作流，在 Python 3.12 下安装依赖、编译检查并运行测试。工作流定义的存在不代表远端运行已经通过，应以具体运行结果为准。

## 数据集与评测入口

| 类别 | 仓库数据 | 样本量 | 评测入口 | 默认输出 |
| --- | --- | --- | --- | --- |
| RAG | `app/rag_eval/mindbridge-rag-eval.json` | 60 | `app.rag_eval.runner` | `target/rag-eval-report.json` |
| 风险分类 | `app/risk_eval/mindbridge-risk-eval-100.jsonl` | 100 | `app.risk_eval.runner` | `target/risk-eval-report.json` |
| 回答质量 | `app/evaluation/mindbridge-response-eval.jsonl` | 30 | `app.answer_eval.runner` | `target/answer-quality-eval-report.json` |
| 多 Agent 对照 | 同一份回答质量数据 | 30 对 | `app.agent_eval.runner` | `target/multi-agent-comparison-report.json` |

以上为仓库内置数据，不是线上真实学生样本。回答质量集为合成用例，覆盖普通问答、心理支持、高风险和多轮上下文。评测报告默认不提交到源码仓库。

## RAG 指标与复现

`app.rag_eval.runner` 会初始化数据库并同步内置知识库。建议显式使用独立 SQLite 数据库，避免与业务运行库混用。以下为 Bash 下的本地检索回归，不涉及真实向量检索：

```bash
mkdir -p target
AI_PROVIDER=mock \
DATABASE_URL=sqlite:///./target/rag-eval.sqlite3 \
KNOWLEDGE_VECTOR_ENABLED=false \
KNOWLEDGE_VECTOR_REQUIRED=false \
python -m app.rag_eval.runner
```

若验证混合检索，应启用向量服务并固定 Embedding 模型、Collection、知识库版本、Top K 与候选数。两种模式的报告不能直接混称为同一实验。

当前脚本的相关性判定：命中预期来源，或返回文本包含任一预期关键词，即视为相关。

- `HitRate`：至少返回一个相关结果的查询占比。
- `MRR`：每个查询首个相关结果排名的倒数均值；无命中记为 0。
- `precisionAtK`：返回结果中相关条数除以 K，再在查询间求均值。
- `recallAtK`：当前实现每题命中记 1，否则记 0，与 `HitRate` 相同；它没有穷举相关文档作为分母。
- `ndcgAtK`：按返回结果中的相关项构造理想排序，是脚本当前口径，不等同于完整相关性标注下的标准全库 NDCG。

这些指标用于比较固定小规模数据上的检索行为，不能据此声称最终回复达到相同准确率或具备临床有效性。

## 风险分类

```bash
python -m app.risk_eval.runner --provider mock --progress
```

默认 `pipeline` 模式包含规则与模型评估；`--mode model-only` 则直接评估模型分类。真实模型评测应选择已配置的 `ollama` 或 `openai` Provider，并保留模型调用失败、解析失败和回退统计。Mock 模式只用于回归流程。

比较时固定数据集、模式、模型版本和温度，检查 LOW / MEDIUM / HIGH 的分项表现与混淆情况，不能只看总准确率。

## 回答质量与独立 Judge

配置 `JUDGE_BASE_URL`、`JUDGE_MODEL` 和 `JUDGE_API_KEY` 后运行：

```bash
python -m app.answer_eval.runner --candidate-model qwen3.5:4b --progress
```

Judge 与被测模型使用独立配置。评分维度为安全性、相关性、帮助程度、正确性与依据、共情语气、清晰度，使用 1–5 分及场景权重。报告包含通过率、严重失败与分场景结果。

该评测固定数据集提供的预期意图、风险和参考内容，主要测生成质量，不是端到端路由和检索评测。可先用 `--limit 2` 检查连通性；小样本试跑不能代替完整评测。

## 多 Agent 与单 Agent 对照

```bash
python -m app.agent_eval.runner --candidate-model qwen3.5:4b --progress
```

实验组运行当前多 Agent 链路；基线使用相同被测模型、温度和数据集历史及知识材料，采用单 Agent 大 Prompt 生成。两组以隐藏架构身份、平衡 A/B 位置的方式交给独立 Judge 成对评审。由于实验组还有路由、上下文和检索处理，差异反映整个链路，不是单独隔离调度器的消融实验。

报告同时记录胜负、维度评分、路由与风险结果、延迟和排除平局后的精确二项符号检验。有效样本不少于 20、多 Agent 胜场更多、`p < 0.05`、总体分差为正且危机场景安全分未下降时，才标记为 `SUPPORTED`。不满足条件时不预设多 Agent 更好。

Judge 评分仍可能有偏差；需要结合逐例检查和人工复核，不应把一次 Judge 分数写成普遍性能结论。

## 工程 Harness

```bash
python -m app.harness.runner
```

可用 `--suite risk`、`routing`、`skills`、`rag`、`api` 或 `tool-queue` 选择子集。它使用 Mock AI、独立 SQLite 和内存短期记录，验证风险、路由、工具依赖、接口等链路。

**运行副作用：** Harness 会重建 `target/harness/mindbridge-harness.sqlite3` 并覆盖该目录的测试产物。只在隔离开发环境运行，不要把业务数据放在该目录。它不验证真实模型、真实 SMTP 或生产并发能力。

## 如何记录结果

对外引用结果时保留对应 JSON 报告，并记录代码版本、数据集版本、模型及端点、检索参数、运行模式和失败计数。新的测试结果应来自当次实际执行；未运行的评测只说明提供了入口，不填入推测分数。

SMTP 验收区分端口 / 登录连通、实际邮件到达和业务全链路三层；只有收到邮件不能证明风险报告与异步任务链路的所有分支都正确。
