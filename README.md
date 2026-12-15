# GGUF на ROCm · Radeon AI PRO R9700

Локальный Docker-проект для **AMD Radeon AI PRO R9700 (`gfx1201`, 32 GiB VRAM)**:
запуск моделей через локальный API и воспроизводимые бенчмарки.
Это проверенная конфигурация конкретной машины, не универсальный рецепт для любых GPU.
Поддерживаются и модели целиком в VRAM, и offload в RAM.

## Версии по умолчанию

<!-- versions:begin -->
| Компонент | Версия |
|---|---|
| gguf-rocm-docker | 3.2.0 |
| Colibri (HIP и Vulkan) | v2.4.0 (`3f367b9b`) |
| База Colibri HIP | `hardandheavy/llama-rocm:3.1.0` |
| llama.cpp API | `ghcr.io/ggml-org/llama.cpp:server-rocm-b13258` |
| Strata (RDNA4) | `ghcr.io/niko1221/strata:0.2.31-rocm-gfx120x` |
| Open WebUI | `ghcr.io/open-webui/open-webui:v0.14.0` |
| База Colibri Vulkan | `debian:trixie-slim` |
| Dockerfile frontend | `docker/dockerfile:1.29.0` |
<!-- versions:end -->

Образы закреплены по digest, Colibri — по Git commit. Чтобы обновить закреплённые версии,
измените `versions.json` и выполните `make versions && make check`. При обновлении Strata
сверьте `docker/strata-entrypoint.sh` с одноимённым скриптом нового upstream-релиза.
История изменений — в [CHANGELOG](CHANGELOG.md).

## Первый локальный агент

Для одного клиента с инструментами на R9700 начните с `make run-llama-agent`:
тот же Qwen3.6, один слот 32K, без MTP и Open WebUI. После готовности `/health` вызовите
`make smoke-llama-agent`. [Подробно: настройки клиента, RX 9060 XT и проверка без WAN](docs/AGENT.md).
Все опубликованные порты, включая UI, теперь привязаны к **127.0.0.1**. Для другой машины
используйте туннель. Для браузера llama.cpp разрешён только тот же origin; нативные API-клиенты
не требуют CORS. Это не авторизация — не подключайте недоверенные контейнеры к сети backend.

## Рабочие профили и предыдущие замеры

| Назначение | Стек | Что проверялось до 3.1.0 |
|---|---|---|
| Основная работа, agent/coder | **Qwen3.6-35B-A3B UD-Q4_K_XL + Strata 0.2.9 batch MTP** | 154,14 tok/s decode; agent/coder smoke 3/3 |
| Сложные задачи | **Qwen3.8 Flash-Next IQ2_XS + Strata MTP** | Рабочий тяжёлый профиль; превосходство на сложных задачах отдельно не доказано |
| Контроль и fallback | llama.cpp ROCm | Qwen3.6 non-MTP и draft-MTP |
| Альтернативный runtime | Colibri HIP | Qwen3.6 без MTP |

Источники и ограничения измерений: [BENCHMARKS](docs/BENCHMARKS.md).
Скорость и один маленький smoke suite не доказывают общее качество модели.
Другие модели, параметры Colibri и инструкции для Open WebUI — в [справочнике](docs/REFERENCE.md).

## Подготовка

- Linux x86_64, Docker/BuildKit, `make`, `curl`, Python 3, `openssl`;
- для `make check` и agent/coder: Linux x86_64 с объединённым `/usr`, системным Python 3,
  `bubblewrap` (с `--disable-userns`), `prlimit` из `util-linux` и доступными user namespaces;
- рабочий amdgpu, `/dev/kfd` и `/dev/dri`; ROCm runtime внутри образов;
- Qwen3.6 GGUF — 21,28 GiB; Flash-Next — около 63,3 GiB и значительный host RAM;
- CPU этой машины — Ryzen 7 3700X, RAM — 60 GiB + swap;
- Для Colibri HIP `make build-colibri` использует опубликованный `hardandheavy/llama-rocm:3.1.0` с ROCm 10.2.0; сборка соседнего проекта не обязательна.

```bash
cp -n .env.example .env
```

`make run-*-api` определяет GPU GID и создаёт отсутствующие ключи в `.env`.
**Существующий `.env` не заменяется.** Старые defaults могут указывать Flint/Flash-Next:
для воспроизводимости ниже заданы явные параметры. Меняем стек только после остановки
предыдущего: у всех общий порт 8080 и Docker project `gguf-rocm`.
При обновлении проверьте, не зафиксированы ли старые образы в `.env`, и сохраните резервную
копию `data/open-webui` и `data/strata`: новые версии могут обновить формат данных.

## Быстрый старт: основной стек

```bash
make model-qwen36
make verify-model-qwen36
make run-qwen36
```

API: `http://localhost:8080/v1`, ключ `STRATA_API_KEY` из `.env`.
Логи: `make logs-strata`; остановка: `make stop-strata`.
Для Open WebUI используйте `make run-strata` с параметрами профиля из `.env.example`.
Для бенчмарков UI не запускаем. MTP проверяем по `drafts offered/accepted > 0` в логах,
не только по загрузке head. Не заменяйте parallel setting на `STRATA_SET=batch=2`.

## Сложные задачи: Flash-Next + Strata

```bash
make stop-strata
make model-flash-next
make model-flash-next-mtp
STRATA_FAMILY=qwen STRATA_MODEL=IQ2_XS STRATA_MODEL_PATH=/models \
STRATA_CONTEXT=32k STRATA_PARALLEL=1 STRATA_VISION=off \
STRATA_MTP=on STRATA_DRAFTING=mtp STRATA_BATCH_MTP=0 \
PRESET=flash-next-work make run-strata-api
```

Это другой модельный профиль, не перенос batch-параметров Qwen3.6. Требует RAM/offload;
его скорость нельзя сравнивать с Qwen3.6 как чистую разницу backend.

## llama.cpp: контекст 256K

По умолчанию llama.cpp запускает Qwen3.6 с нативным окном **262 144 токена на один запрос**,
Flash Attention и KV-кэшем `f16`. Окно включает системный prompt, историю и будущий ответ.

```bash
make model-qwen36      # только если GGUF ещё не скачан
make run-llama-api
```

API: `http://127.0.0.1:8080/v1`. Если в существующем `.env` указан старый контекст,
поставьте `LLAMA_CTX=262144`. Для меньшего расхода VRAM можно запустить
`LLAMA_CTX=131072 make run-llama-api`. Замеры: [длинный контекст](docs/CONTEXT.md).

## Qwen3.6: длинный контекст на Strata и Colibri

С тем же GGUF доступны отдельные профили. Запускайте только один backend за раз.

```bash
make run-strata-long   # 128K, один слот, без MTP
make run-colibri-long  # Qwen3.6, 32K, HIP, без MTP
```

`make run-qwen36` по-прежнему запускает Strata на 32K с двумя слотами и batch MTP.
`make run-colibri-long` выбирает Qwen3.6 только для этого запуска, не меняя обычную
модель Colibri в `.env`. Почему размеры различаются: [замеры контекста](docs/CONTEXT.md).

## Qwen3.6-35B-A3B: один GGUF для трёх backend

Для сопоставимой матрицы используется MTP-aware UD-Q4_K_XL из отдельного репозитория Unsloth.
Файл занимает 21,28 GiB, используется preset Strata `ud-q4_k_xl` и оставляет запас под context/runtime
на 32-GiB R9700. Revision и официальный LFS SHA-256 закреплены:

```bash
make model-qwen36
make verify-model-qwen36
```

Для сравнения скорости ниже у всех один GGUF и контекст 32K; это не лимит движков.
Запускайте backends по очереди.

```bash
# llama.cpp, базовый профиль без MTP
LLAMA_GGUF=Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf \
LLAMA_MODEL_ID=qwen36-llama LLAMA_CTX=32768 LLAMA_SPEC_TYPE=none \
  make run-llama-api

# llama.cpp, embedded MTP; замерять отдельно от baseline
LLAMA_GGUF=Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf \
LLAMA_MODEL_ID=qwen36-llama LLAMA_CTX=32768 LLAMA_SPEC_TYPE=draft-mtp \
  make run-llama-api

# Strata, профиль batch MTP
STRATA_FAMILY=qwen36 STRATA_MODEL=ud-q4_k_xl \
STRATA_MODEL_PATH=/models/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf \
STRATA_CONTEXT=32k STRATA_VISION=off STRATA_PARALLEL=2 \
STRATA_MTP=on STRATA_DRAFTING=mtp STRATA_BATCH_MTP=1 \
PRESET=qwen36-work make run-strata-api

# Colibri: базовый профиль без MTP
COLIBRI_GGUF=Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf \
COLIBRI_CTX=32768 Q36_MTP=0 make run-colibri-api
```

Для этого GGUF оставьте `Q36_MTP=0` в Colibri HIP: v2.2.0 распознавал встроенный NextN head,
но при `Q36_MTP=1` отклонял формат его экспертов (`invalid MTP expert`). На новом стеке нужен повторный тест.

Полный прогон одного профиля: correctness, throughput, agent/coder и логи. **Останавливает активный стек.**

```bash
LABEL_SUFFIX=-v3.2.0 bash scripts/run-qwen36-backend.sh llama-off
LABEL_SUFFIX=-v3.2.0 bash scripts/run-qwen36-backend.sh llama-mtp
LABEL_SUFFIX=-v3.2.0 bash scripts/run-qwen36-backend.sh strata-off
LABEL_SUFFIX=-v3.2.0 bash scripts/run-qwen36-backend.sh strata-mtp
LABEL_SUFFIX=-v3.2.0 bash scripts/run-qwen36-backend.sh colibri-off
```

До запуска подготовьте образы и выполните `make verify-model-qwen36`. Runner запрещает
Compose скачивать и собирать образы. Это не блокирует исходящую сеть самих движков.
Для throughput используются обычные `bench-*` команды. Coding/agent smoke дополнительно проверяет
фактический tool protocol и unit tests, а не оценивает код только по внешнему виду:

```bash
make bench-agent BENCH_LABEL=qwen36-colibri BENCH_BACKEND_KEY_ENV=COLI_API_KEY \
  BENCH_ARGS='--case agent --case coder --runs 3 --warmups 1 --max-tokens 768'
# Для llama.cpp ключ не нужен: BENCH_BACKEND_KEY_ENV=LLAMA_API_KEY
# Для Strata: BENCH_BACKEND_KEY_ENV=STRATA_API_KEY
```

Это небольшой функциональный regression benchmark, **не SWE-bench**. Полные agent wall time,
pass rate и invalid tool calls сохраняются в `data/benchmarks/` рядом с serving-метриками.

## Проверки и измерения

```bash
make check
make bench-strata BENCH_ARGS='--case short --case decode --case prefill --runs 3 --warmups 1 --max-tokens 192'
```

`make check` проверяет shell/Python, unit tests, Compose и Dockerfile; это **не HIP integration test**.
Полный runner останавливает текущие backend/UI и по завершении останавливает тестируемый сервис.
Результаты и logs — в gitignored `data/benchmarks/`, веса — в `data/models/`.
Они остаются локально, не входят в коммиты; перед внешним report нужен отдельный sanitised bundle.
Не публикуйте `.env`, API keys, chats и полный Docker inspect с secrets.

Методика, TTFT/reasoning/decode, WebUI overhead: [BENCHMARKS](docs/BENCHMARKS.md),
[справочник](docs/REFERENCE.md). Backend запускается один, без downloads в measured path.
