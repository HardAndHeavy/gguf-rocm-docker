# Changelog

Версия проекта не совпадает с версиями ROCm и отдельных backend.

## Unreleased

- Профиль 3.2.0: llama.cpp ROCm b13258, Strata 0.2.31 с обновлённым entrypoint,
  Colibri v2.4.0 HIP/Vulkan, Open WebUI v0.14.0. Веса и их контрольные суммы прежние.
- **Смена сетевых настроек:** порты API, UI и benchmark UI публикуются только на 127.0.0.1;
  llama.cpp ограничивает CORS тем же origin. Для доступа с другой машины нужен туннель.
- `make run-llama-agent` и `make smoke-llama-agent` для одного агента с окном 32K.
  Для запуска тестов сгенерированного кода теперь необходимы Bubblewrap и prlimit.
  Полные benchmark-скрипты больше не разрешают Compose скачивать или собирать образы.
  Ошибка agent/coder теперь передаётся вызывающему процессу и в матрице Qwen3.6.
- Исправлена HIP-сборка Colibri v2.4.0: добавлены три отсутствующих соответствия CUDA → HIP
  для проверки указателей. Сборка Vulkan не меняет исходники.

- Профиль llama.cpp по умолчанию: Qwen3.6-35B-A3B UD-Q4_K_XL, 256K токенов на один слот,
  Flash Attention и KV-кэш f16. Формат K и V можно менять отдельно.
- Отдельные профили Qwen3.6 для длинного контекста: `make run-strata-long` (128K)
  и `make run-colibri-long` (32K, HIP). Они не меняют быстрый профиль Strata и выбранную модель Colibri в `.env`.
- `scripts/check-context.py` проверяет обработку запроса почти на всё окно и поиск
  контрольной строки в его начале. Тест использует только стандартную библиотеку Python.

## 3.1.0

- Colibri v2.2.0 для HIP и Vulkan. HIP-сборка наследует опубликованный
  `hardandheavy/llama-rocm:3.1.0` с ROCm 10.2.0; локально собирать базовый образ больше не нужно.
  Локальные Colibri-образы теперь имеют версионные теги, чтобы не запустить старую сборку по ошибке.
- Обновлены llama.cpp ROCm до b12888, Strata RDNA4 до 0.2.22 (Qwen engine 0.1.69),
  Open WebUI до v0.13.5, базовый Debian trixie-slim и Dockerfile frontend до 1.29.0.
  Выбраны опубликованные ROCm-образы: для llama.cpp b12893 и Strata 0.2.23
  эквивалентные теги на момент обновления отсутствовали.
- Обновлён entrypoint Strata с сохранением `STRATA_MTP` → `--mtp` и `STRATA_DRAFTING` → `--drafting`.
- Версии образов и ревизия Colibri закреплены в `versions.json`. `make versions`
  синхронизирует конфигурации, `make check` проверяет их, включая Vulkan override.
- GGUF и их checksums не изменились; опубликованные результаты бенчмарков относятся к предыдущему стеку.
