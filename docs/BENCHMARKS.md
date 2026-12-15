# Radeon AI PRO R9700: измеренные результаты

Дата: 8–9 ноября 2026. GPU: AMD Radeon AI PRO R9700, `gfx1201`, 32 GiB VRAM
(sysfs сообщает 34 208 743 424 байта). CPU: Ryzen 7 3700X. RAM: 60 GiB + 8 GiB swap.

Рабочий фокус: **Qwen3.6 + Strata batch MTP**; тяжёлый профиль — **Flash-Next + Strata**.
Сырые JSON и логи хранятся локально в `data/benchmarks/` и не входят в Git.
Это замеры до обновления проекта до 3.1.0; их нельзя сравнивать с новым стеком без повторного прогона.

## Метод

- Один запрос за раз, API на loopback, Open WebUI не участвует, кроме явно названных тестов.
- `temperature=0`, streaming, `stream_options.include_usage=true`.
- Один warm-up и три измерения; в таблицах — медиана, не лучший прогон.
- В начало каждого prompt добавляется UUID, исключающий exact prefix-cache reuse.
- `decode`: 192 токена, `finish_reason=length`; лимит может целиком уйти в
  reasoning, поэтому время до видимого ответа тогда отсутствует.
- `short`: ответ завершается естественно, поэтому число токенов немного различается.
- `Decode` = `(completion_tokens - 1) / (последнее token event - первое token event)`.
- `Gross` = `completion_tokens / всё время HTTP-запроса`, включая prefill и overhead.
- Основной источник tokens — `usage.completion_tokens` (`completion_tokens_source=stream_usage`).
  Если старый llama-cpp-python не присылает streaming usage, только при `finish_reason=length`
  используется достигнутый request budget (`finish_reason_length`). Для естественно завершённого
  ответа без usage tokens и throughput остаются `null`, а не оцениваются по SSE chunks.
- Литеральные `<think>...</think>` внутри `content` разбираются отдельно: TTFT reasoning не
  ошибочно записывается как TTFT видимого ответа. Сырой hash и `inline_reasoning` сохраняются.
- VRAM — максимум host sysfs sample за весь JSON-run, а не моментальный snapshot после загрузки.
- Не сравнивайте запросы, сделанные во время скачивания весов или образов, с изолированными прогонами.

Команда воспроизведения:

```bash
python3 scripts/benchmark.py \
  --backend LABEL --case short --case decode \
  --runs 3 --warmups 1 --max-tokens 192 \
  --api-key-env COLI_API_KEY \
  --output data/benchmarks/LABEL.json
```

## Qwen3.6-35B-A3B: сопоставимая serving и functional матрица

Общий файл — `unsloth/Qwen3.6-35B-A3B-MTP-GGUF`, revision
`5bc3e238d916f48a861bac2f8a1990a0e9b7e98d`, `Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf`,
22 853 663 008 байт (21,28 GiB), SHA-256
`55983c5a75a1ab969824077b3bb3de4146e82a9234072b48ad4e8f92ad3fe9f1`.
Это документированный preset Strata 0.2.9; тот же GGUF используется без подмены на llama.cpp
b12098 и Colibri `0a5504a1`. Context 32k, vision off, один backend за раз.

Для итоговой серии запросы содержат `temperature=0`, `presence_penalty=0`,
`frequency_penalty=0` и `chat_template_kwargs.enable_thinking=false`. Последние поля важны:
provider-default penalties и 768 reasoning tokens в ранних сериях делали coding outputs пустыми.
Correctness preflight требует законченный ответ на short case и видимый content в decode.
Источники — только `qwen36-*-nothink.json`; старые `qwen36-strata-{off,mtp}.json` и
`qwen36-colibri-mtp.json` являются диагностическими inert-MTP сериями и сюда не входят.

### Throughput

Все числа — медианы трёх measured runs после одного warm-up, 192 completion tokens.
`Prefill TTFT` относится к отдельному prompt длиной около 2,7k tokens; throughput prompts имеют
UUID. VRAM — максимум sysfs за весь JSON-run.

| Backend / профиль | Decode TTFT, s | Decode, tok/s | Gross, tok/s | Prefill TTFT, s | Prefill decode, tok/s | VRAM max |
|---|---:|---:|---:|---:|---:|---:|
| llama.cpp, non-MTP | 0,184 | 74,43 | 69,82 | 0,936 | 73,89 | 22,41 GiB |
| llama.cpp, `draft-mtp` | 0,235 | 100,23 | 90,22 | 1,078 | 109,49 | 23,47 GiB |
| Strata, non-MTP | 0,077 | 115,12 | 110,60 | 0,452 | 112,55 | 28,92 GiB |
| Strata, batch MTP | 0,079 | **154,14** | **145,64** | 0,594 | **156,52** | 28,97 GiB |
| Colibri, non-MTP, lookup off | 0,200 | 85,53 | 78,91 | 4,928 | 38,34 | 22,15 GiB |
| Colibri, `Q36_MTP=1` | **unsupported для этого GGUF** | — | — | — | — | — |

Strata MTP требует `STRATA_PARALLEL=2`, `STRATA_BATCH_MTP=1`, `STRATA_MTP=on` и
`STRATA_DRAFTING=mtp`. Нельзя добавлять `--set batch=2`: Strata считает его конфликтующим с
любым launch/profile parallel override. Несуществующие для qwen35 engine `--spec`,
`--spec-min-p` и `--suffix-draft` не используются. Замеры остаются последовательными, хотя
engine настроен на две session slots; non-MTP baseline имеет одну. Поэтому MTP/off включает
необходимую batch-конфигурацию, а не является изоляцией одного флага при прочих равных.

MTP действительность проверена логами, а не названием профиля:

- llama.cpp создал MTP draft context; 34 request reports содержат 2448 accepted из 3550 generated
  draft tokens (агрегат по всем correctness/throughput/functional prompts, не общий коэффициент
  ускорения). Non-MTP игнорирует `blk.40.nextn.*` tensors, как и ожидается.
- Strata MTP имеет `--batch 2`, drafts offered > 0 в каждом request; суммарно 2219/2858 accepted.
  У non-MTP launch нет `--mtp`, все requests — `drafts accepted 0 of 0`.
- Colibri пишет `[mtp] Q36_MTP=1: the head stays off`. Loader ожидает converted-container
  `mtp.*` (начиная с `mtp.fc.weight`), а выбранный llama.cpp-style GGUF содержит
  `blk.40.nextn.*`. Это unsupported model/container комбинация, не доказанный HIP-дефект.
  Runner завершается exit 4 и сохраняет `qwen36-colibri-mtp-nothink-unsupported.txt`.
- Strata и Colibri разместили все 10 240 routed experts в VRAM. У Colibri 40 layers, 190 trunk
  matrices и lm_head находятся на HIP device; сообщения `[CUDA]` обозначают общий CUDA/HIP ABI.

### Functional: реальные tools, изменённые файлы и tests

**Изменение методики после этих измерений.** Теперь сгенерированный Python запускается
в Bubblewrap без сети, с read-only fixture и лимитами ресурсов. Без работающей изоляции
benchmark останавливается, не переходит к запуску на хосте. Это не замена отдельной VM
для недоверенных задач. Для успеха `agent` нужно увидеть ошибку после чтения файла,
исправить код и получить успешный результат всех четырёх тестов. Ранний выход с кодом 0
недостаточен. Старые wall times не включают эту изоляцию.

`agent` получает только `read_file`, `write_file`, `run_tests`; `coder` возвращает один Python
source file. Каждый run создаёт свежий fixture, применяет изменение к `statistics_utils.py` и
запускает фиксированный `python3 -m unittest discover -s . -p test_*.py -v`. В таблице wall —
медиана успешных runs; `completion` помогает увидеть цену более длинного ответа. Это smoke
benchmark, не SWE-bench и не оценка общего интеллекта.

| Модель / backend / профиль | Agent | Agent wall, s | Coder | Coder wall, s | Coder completion tokens |
|---|---:|---:|---:|---:|---:|
| Qwen3.6, llama.cpp non-MTP | 3/3 | 5,835 | 3/3 | 1,881 | 121 |
| Qwen3.6, llama.cpp MTP | 3/3 | 3,716 | 3/3 | 1,080 | 121 |
| Qwen3.6, Strata non-MTP | 3/3 | 3,518 | 3/3 | 1,221 | 120 |
| Qwen3.6, Strata MTP | **3/3** | **2,356** | **3/3** | **0,781** | 121 |
| Qwen3.6, Colibri non-MTP | 3/3 | 14,940 | 3/3 | 2,193 | 120 |

Все Qwen3.6 runs сделали четыре валидных tool calls в agent case, без invalid calls.
У естественно завершённых задач длина ответа различается, поэтому wall time нельзя
пересчитывать из decode tok/s.

**Выбор для этой R9700 на текущем smoke suite:**

- **Agent platform:** Qwen3.6 UD-Q4_K_XL на **Strata 0.2.9 с реально активным batch MTP** —
  3/3 PASS, 2,36 s; следующий non-MTP Strata — 3,52 s. Длинный prefill Colibri делает его
  неподходящим primary agent stack для этого GGUF, несмотря на приличный короткий decode.
- **Coder platform:** тот же **Qwen3.6 + Strata MTP** — 3/3 PASS, 0,78 s; llama.cpp MTP —
  практичный fallback с 1,08 s. Выбор ограничен одним маленьким regression task.

Runner — `scripts/run-qwen36-backend.sh`.

## Qwen3.8 Flash Next IQ2_XS: Colibri против Strata

Один и тот же GSQ-RCO GGUF. Strata 0.2.9 использует MTP Q2, `--spec 4`, KV int8 и 32k context;
Colibri — pinned host pool, 8k context, без активного MTP. Это сравнение рабочих пресетов.

| Backend / HTTP path | TTFT, s | Decode, tok/s | Gross, tok/s | Всего, s | VRAM max |
|---|---:|---:|---:|---:|---:|
| Colibri direct `/v1` | 2,311 | 63,37 | 36,06 | 5,325 | 31,79 GiB |
| Colibri → Open WebUI `/openai` | 1,858 | 64,28 | 39,82 | 4,822 | 31,79 GiB |
| Colibri → Open WebUI полный `/api` | 1,868 | 63,61 | 39,45 | 4,867 | 31,79 GiB |
| Strata direct `/v1` | 0,819 | **89,82** | **65,16** | 2,947 | 31,83 GiB |
| Strata → Open WebUI `/openai` | 0,807 | 98,67 | 70,97 | 2,705 | 31,82 GiB |
| Strata → Open WebUI полный `/api` | 0,805 | 99,61 | 70,29 | 2,732 | 31,83 GiB |

Все строки — `decode`, 192 токена, один warm-up и медиана трёх измерений контрольной серии.
В коротком direct case Colibri получил TTFT 1,667 с, видимый ответ 2,652 с, decode 52,28 и
gross 20,76 tok/s; Strata — 0,683 с, 1,251 с, 93,75 и 43,25 tok/s соответственно.

**Вывод:** на этих пресетах Strata быстрее Qwen в **1,42 раза по direct decode** и
в **1,81 раза по direct gross**, с заметно меньшим TTFT. Open WebUI не добавляет устойчивой
большой задержки ни одному backend. Более поздние Strata `/openai` и `/api` серии дали 98–100 tok/s
против 89,82 direct; порядок серий, speculative/cache history и обычная вариативность влияют на
эти различия, поэтому нельзя называть proxy «ускорителем». Утверждение, что Colibri всегда быстрее
Strata на Qwen, контрольные измерения не подтверждают. Таблица воспроизводится из `data/benchmarks/control-{colibri,strata}-qwen-*.json`.

В контрольном запуске Colibri API стал доступен примерно через 215 с
(warmstart экспертов 70,1 с; чтение host pool 94,8 с; page-locked allocation 34,2 с),
Strata — через 106 с. Это наблюдаемые запуски с уже существующими metadata/history и горячим
страничным кэшем, не контролируемый cold-boot benchmark.
