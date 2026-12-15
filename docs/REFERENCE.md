# Справочник по запуску и настройкам

Основной запуск и сравнение профилей Qwen3.6 — в [README](../README.md).

- `compose.colibri.yaml` — [Colibri](https://github.com/JustVugg/colibri), ROCm/HIP;
- `compose.colibri-vulkan.yaml` — альтернативный Colibri/Vulkan и будущий Kimi K3 GPU backend;
- `compose.strata.yaml` — [Strata](https://github.com/Niko1221/Strata), ROCm;
- `compose.llama.yaml` — [llama.cpp](https://github.com/ggml-org/llama.cpp), ROCm;
- `compose.bench-webui.yaml` — изолированный Open WebUI только для benchmark-матрицы.

Результаты на R9700 и методика — в [BENCHMARKS](BENCHMARKS.md).

## Почему база `llama-rocm`, а не чистый `transformers-rocm`

Образ наследуется от опубликованного `hardandheavy/llama-rocm:3.1.0` (база
`hardandheavy/transformers-rocm:3.1.0`). В нём есть ROCm/HIP 10.2.0, rocWMMA,
поддержка `gfx1201` и исправления совместимости ROCm-библиотек. Colibri добавляет только
свои pinned C/CUDA-HIP/Vulkan engines. Не нужно поддерживать второй ROCm toolchain или
собирать его из ComfyUI-проекта.

В Colibri v2.4.0 `cu_xb.cu` использует три имени CUDA без соответствий в HIP.
`docker/colibri-hip-pointer.patch` добавляет тип, функцию запроса и константу host memory
только в сборку HIP. При смене upstream проверьте, нужен ли ещё патч: `git apply` намеренно
останавливает сборку при конфликте. `docker build --check` не компилирует код.

Текущие версии и ревизии перечислены в [README](../README.md#версии-по-умолчанию) и
`versions.json`. `COLIBRI_REF`, `COLIBRI_ROCM_IMAGE` и `COLIBRI_HIP_ARCH` можно переопределить
до сборки. Для сравнения версий доступны также `LLAMA_SERVER_IMAGE`, `STRATA_IMAGE`
и `OPENWEBUI_IMAGE`. При откате Strata используйте entrypoint от соответствующей версии,
а для Open WebUI — совместимую копию каталога данных.

## Требования

- Linux x86_64, Docker с BuildKit, `make`, `curl`, Python 3;
- AMD GPU с `/dev/kfd` и `/dev/dri`; ROCm на хост устанавливать не нужно;
- для текущего образа — архитектура `gfx1201` (Radeon AI PRO R9700); для другой карты
  задайте `COLIBRI_HIP_ARCH` и пересоберите образ;
- место на диске: Qwen IQ2_XS ~63,3 GiB, Flint ~23,3 GiB, GLM IQ2_XXS ~94,8 GiB;
- для быстрого Qwen-профиля Colibri — около 40 GiB RAM под контейнер плюс остальная система;
  для измеренного GLM-профиля — около 50 GiB под контейнер; на машине с 60 GiB RAM использовался swap.

## Быстрый старт: Qwen3.8 Flash Next на Colibri

```bash
cp -n .env.example .env       # существующий .env не перезаписывается
make model-flash-next
```

В `.env` выберите первый shard:

```dotenv
COLIBRI_GGUF=Qwen3.8-Flash-Next-GSQ-RCO-IQ2_XS-00001-of-00002.gguf
COLIBRI_CTX=8192
COLIBRI_RAM=48
COLI_CUDA_CHAIN_POOL=1
Q38_MTP=0
```

Сборка и API без Open WebUI:

```bash
make build-colibri
make run-colibri-api
make smoke-colibri
```

API: `http://localhost:8080/v1`. Ключ `COLI_API_KEY` автоматически создаётся в `.env`.
Smoke ждёт реальный `/v1/models` до 10 минут: TCP `healthy` может наступить раньше конца
warmstart. Полный стек с Open WebUI запускается отдельно:

```bash
make run-colibri
# Open WebUI: http://localhost/
```

Остановка и логи:

```bash
make logs-colibri
make stop-colibri
```

## Flint

```bash
make model-flint
COLIBRI_GGUF=flint-UD-Q4_K_XL.gguf make run-colibri-api
```

Или на llama.cpp (после остановки Colibri):

```bash
LLAMA_GGUF=flint-UD-Q4_K_XL.gguf LLAMA_MODEL_ID=flint-llama \
LLAMA_CTX=8192 LLAMA_SPEC_TYPE=none make run-llama-api
```

Для Flint используйте Colibri или llama.cpp; профили Strata в этом проекте предназначены для Qwen.

## GLM-5.3-Flash UD-IQ2_XXS

Скачивание четырёх частей с resume:

```bash
make model-glm53-flash
# повторный запуск после обрыва продолжит .part-файлы
```

Файлы скачиваются последовательно: на этой машине параллельные HTTP Range-потоки Hugging Face
были нестабильны и не дали суммарного ускорения. После скачивания обязательно проверьте все части
по официальным Hugging Face LFS SHA-256:

```bash
make verify-model-glm53-flash
```

Проверка сама не запускает загрузку: если какой-то GGUF отсутствует или повреждён, команда завершится
с ошибкой. При обрыве снова выполните `make model-glm53-flash`, затем повторите проверку. После её
успешного завершения укажите первую часть в `.env`:

```dotenv
COLIBRI_GGUF=GLM-5.3-Flash-UD-IQ2_XXS-00001-of-00004.gguf
COLIBRI_CTX=8192
COLIBRI_RAM=48
```

Далее `make run-colibri-api`. Первый запуск большой модели может быть долгим: API поднимается
только после загрузки весов и warmstart. Healthcheck имеет стартовый период 10 минут, но это
не ограничение самой загрузки.

## Честный benchmark без Open WebUI

```bash
make bench-colibri BENCH_ARGS='--case short --case decode --runs 3 --warmups 1 --max-tokens 192'
make bench-strata  BENCH_ARGS='--case short --case decode --runs 3 --warmups 1 --max-tokens 192'
```

Клиент использует только Python stdlib и streaming OpenAI API. Каждый запрос начинается с
уникальной метки, чтобы повторные прогоны не попадали в exact prefix cache. Сохраняются:

- HTTP headers time и время до первого SSE event;
- TTFT по первому `reasoning_content` **или** `content`;
- отдельный TTFT до первого видимого `content`;
- точные `completion_tokens` из `stream_options.include_usage` и источник этого числа;
  при отсутствии usage только `finish_reason=length` позволяет использовать достигнутый budget;
- decode tok/s между первым и последним событием, gross tok/s за весь запрос;
- p50/p95 интервалов SSE events, finish reason, queue wait;
- VRAM, GPU busy и доступная RAM с хоста во время теста.

JSON и CSV создаются в `data/benchmarks/`. Сводная Markdown-таблица:

```bash
python3 scripts/benchmark_report.py \
  data/benchmarks/colibri-qwen-final-3.0.2-pool.json \
  data/benchmarks/strata-qwen-baseline-0.2.9-mtp.json
```

`--request-json '{"enable_thinking":false}'` добавляет backend-specific параметры запроса,
`--save-text` сохраняет текст ответов. По умолчанию сохраняются только хэши и длины текстов.
Если backend возвращает `<think>` прямо в `content`, parser отделяет reasoning от видимого
ответа и ставит `inline_reasoning=true`. SSE chunks не выдаются за точные tokens.

Runtime-память и digest образа без env/secrets сохраняются отдельно:

```bash
python3 scripts/capture-runtime.py CONTAINER data/benchmarks/LABEL-runtime.json
```

## Тот же запрос через изолированный Open WebUI

Сначала запустите один backend, затем sidecar с явным внутренним URL и именем его ключа:

```bash
make run-bench-webui BENCH_BACKEND_URL=http://colibri:8080/v1 BENCH_BACKEND_KEY_ENV=COLI_API_KEY
make auth-bench-webui
make bench-webui-openai BENCH_LABEL=colibri-qwen \
  BENCH_ARGS='--case short --case decode --runs 3 --warmups 1 --max-tokens 192'
make bench-webui-full BENCH_LABEL=colibri-qwen \
  BENCH_ARGS='--case short --case decode --runs 3 --warmups 1 --max-tokens 192'
make stop-bench-webui
```

Для Strata используйте `BENCH_BACKEND_URL=http://strata:8080/v1` и
`BENCH_BACKEND_KEY_ENV=STRATA_API_KEY`; для llama.cpp — `http://llama-cpp:8080/v1` и
`BENCH_BACKEND_KEY_ENV=LLAMA_API_KEY` (helper сам передаёт безопасный placeholder,
потому что у закреплённого llama-server нет auth).

`bench-webui-openai` измеряет `/openai/chat/completions`, а `bench-webui-full` — полный
`/api/chat/completions`. UI слушает отдельный порт **3300**, хранит БД только в
`data/open-webui-bench`, а учётные данные — в gitignored `data/open-webui-bench-auth.env`
с режимом 0600. Реальные `data/open-webui`, chats/uploads/settings не используются.
RAG retrieval, web search, image generation, code interpreter и внешние downloads отключены,
чтобы инициализация embedding-модели не смешивалась с latency инференса.

## Qwen: важные настройки ROCm

### Pinned host pool — быстрый, но тяжёлый

```dotenv
COLI_CUDA_CHAIN_POOL=1
```

На R9700 пул занимает около 34,6 GiB page-locked RAM, но резко ускоряет prefill. При `0`
контейнерный RSS в проверке упал примерно с 40 до 5 GiB, а запуск сократился примерно со
194 до 80 секунд. Цена: TTFT вырос с 1,78 до 7,95 с, gross throughput упал с 36,7 до
15,9 ток/с. Поэтому low-RAM режим не используется по умолчанию.

Не путайте `COLI_CUDA_HOST_POOL` и `COLI_CUDA_CHAIN_POOL`: для Qwen3.8 chain pool управляет
именно вторая переменная.

### MTP

```bash
make model-flash-next-mtp
```

```dotenv
COLIBRI_MTP=mtp-Qwen3.8-Flash-Next-Q2_0.gguf
Q38_MTP=1
```

На предыдущем стеке ROCm draft head исполнялся на CPU: при высоком acceptance замер показал
замедление с 55,8 до 49,8 ток/с и рост TTFT. До повторного замера `Q38_MTP=0` оставлен
по умолчанию. `COLIBRI_MTP=off` отключает auto-discovery отдельного файла MTP.

### Прочие необязательные параметры

`COLIBRI_CAP`, `COLIBRI_VRAM`, `COLIBRI_KV_SLOTS`, `COLIBRI_POLICY` передаются в `coli serve`
только когда непустые. `OMP_NUM_THREADS=8` соответствует Ryzen 7 3700X; для другого CPU
настройте под физические ядра. Имена `COLI_CUDA` и сообщения `[CUDA]` — внутренний общий
CUDA/HIP ABI upstream; на AMD используется `libamdhip64`, не NVIDIA CUDA.

## Open WebUI и диагностика «лага»

- Для чистых замеров используйте `run-*-api`: UI исключён полностью.
- Полный `/api/chat/completions` и `/openai/chat/completions` Open WebUI были проверены
  отдельно; существенной задержки на Flint не обнаружено.
- Первый запуск с пустым `data/open-webui` может занять минуты: Open WebUI скачивает
  sentence-transformers embedding model для RAG. Это подготовка UI, а не генерация.
- Смотрите не только TTFT reasoning, но и `content_ttft_s`: длинные размышления могут выглядеть
  в браузере как пауза перед видимым ответом.
- HTTP `/health` нельзя использовать как короткий Docker healthcheck во время генерации:
  занятый engine отвечает с задержкой. В Compose используется TCP probe, а реальная генерация
  проверяется отдельно через `make smoke-colibri`.

## Vulkan и Kimi K3

```bash
docker compose -p gguf-rocm -f compose.colibri.yaml \
  -f compose.colibri-vulkan.yaml up -d --build colibri
```

Вернуть ROCm: `make run-colibri-api` (при смене Dockerfile — `make build-colibri`). Теги
ROCm и Vulkan раздельные. Vulkan — альтернативный backend, не основной профиль.

## Проверки проекта

```bash
make check
```

Команда проверяет Bash syntax, Python compile, unit-тесты benchmark, Compose config и оба
Dockerfile. Полный inference smoke требует запущенную модель: `make smoke-colibri`.
