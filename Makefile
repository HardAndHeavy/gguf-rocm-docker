.DEFAULT_GOAL := run-strata

include models.mk
export MODELS_DIR

COMPOSE := docker compose -p gguf-rocm
API_UP_FLAGS ?=
LLAMA_AGENT_CTX ?= 32768
LLAMA_AGENT_SPEC_TYPE ?= none
BENCH_ARGS ?=
BENCH_BACKEND_URL ?= http://colibri:8080/v1
BENCH_BACKEND_KEY_ENV ?= COLI_API_KEY
BENCH_LABEL ?= model-backend
COLIBRI_LONG_CTX ?= 32768
CHECK_ENV := COLI_API_KEY=check STRATA_API_KEY=check VIDEO_GID=44 RENDER_GID=45
BENCH_CHECK_ENV := BENCH_BACKEND_URL=http://colibri:8080/v1 BENCH_BACKEND_API_KEY=check BENCH_WEBUI_SECRET=check

run-%: FORCE
	$(COMPOSE) -f compose.$*.yaml up -d

stop-%: FORCE
	$(COMPOSE) -f compose.$*.yaml down --remove-orphans

logs-%: FORCE
	$(COMPOSE) -f compose.$*.yaml logs -f --tail=100

# API-only targets avoid Open WebUI startup work and isolate inference benchmarks.
run-llama-api: prepare-llama
	$(COMPOSE) -f compose.llama.yaml up -d $(API_UP_FLAGS) llama-cpp

# Same GGUF and alias as the ordinary llama profile, smaller working context.
run-llama-agent:
	LLAMA_CTX=$(LLAMA_AGENT_CTX) LLAMA_SPEC_TYPE=$(LLAMA_AGENT_SPEC_TYPE) $(MAKE) run-llama-api

smoke-llama-agent:
	python3 scripts/agent_benchmark.py --backend llama-agent --api-key-env LLAMA_API_KEY \
		--case agent --runs 1 --warmups 0 --timeout 120 \
		--request-json '{"chat_template_kwargs":{"enable_thinking":false}}' $(BENCH_ARGS)

run-strata-api: prepare-strata
	$(COMPOSE) -f compose.strata.yaml up -d $(API_UP_FLAGS) strata

run-colibri-api: prepare-colibri
	$(COMPOSE) -f compose.colibri.yaml up -d $(API_UP_FLAGS) colibri

run-qwen36:
	STRATA_FAMILY=qwen36 STRATA_MODEL=ud-q4_k_xl \
		STRATA_MODEL_PATH=/models/Qwen3.6-35B-A3B-UD-Q4_K_XL.gguf \
		STRATA_CONTEXT=32k STRATA_VISION=off STRATA_PARALLEL=2 \
		STRATA_MTP=on STRATA_DRAFTING=mtp STRATA_BATCH_MTP=1 \
		PRESET=qwen36-work $(MAKE) run-strata-api

# Long-document profile; keep the two-slot MTP profile above unchanged.
run-strata-long:
	STRATA_FAMILY=qwen36 STRATA_MODEL=ud-q4_k_xl \
		STRATA_MODEL_PATH=/models/$(QWEN36_FILE) \
		STRATA_CONTEXT=128k STRATA_VISION=off STRATA_PARALLEL=1 \
		STRATA_KV= STRATA_TUNE=skip STRATA_SET= \
		STRATA_MTP=off STRATA_DRAFTING=off STRATA_BATCH_MTP=0 \
		PRESET=qwen36-context-128k $(MAKE) run-strata-api

# Select Qwen3.6 without overwriting the user's normal Colibri model in .env.
run-colibri-long:
	COLIBRI_GGUF=$(QWEN36_FILE) COLIBRI_CTX=$(COLIBRI_LONG_CTX) COLIBRI_RAM=48 \
		COLIBRI_MTP=off COLIBRI_KV_SLOTS=1 Q36_MTP=0 COLI_LOOKUP=0 \
		COLI_CUDA_CHAIN_POOL=1 COLI_CUDA_CHAIN_LAYERWISE=1 $(MAKE) run-colibri-api

run-strata: prepare-strata
run-colibri: prepare-colibri
run-llama: prepare-llama

prepare-strata prepare-colibri prepare-llama:
	bash scripts/prepare-gpu.sh $(@:prepare-%=%)

build-colibri: prepare-colibri
	$(COMPOSE) -f compose.colibri.yaml build colibri

smoke-colibri:
	$(COMPOSE) -f compose.colibri.yaml exec -T colibri python3 < scripts/check-colibri.py

bench-colibri:
	python3 scripts/benchmark.py --backend colibri --api-key-env COLI_API_KEY $(BENCH_ARGS)

bench-strata:
	python3 scripts/benchmark.py --backend strata --api-key-env STRATA_API_KEY $(BENCH_ARGS)

bench-llama:
	python3 scripts/benchmark.py --backend llama --api-key-env LLAMA_API_KEY $(BENCH_ARGS)

bench-agent:
	python3 scripts/agent_benchmark.py --backend $(BENCH_LABEL) \
		--api-key-env $(BENCH_BACKEND_KEY_ENV) $(BENCH_ARGS)

run-bench-webui:
	python3 scripts/openwebui-bench.py up --backend-url $(BENCH_BACKEND_URL) --backend-key-env $(BENCH_BACKEND_KEY_ENV)

auth-bench-webui:
	python3 scripts/openwebui-bench.py auth

stop-bench-webui:
	python3 scripts/openwebui-bench.py down

bench-webui-openai:
	python3 scripts/benchmark.py --backend $(BENCH_LABEL)-openwebui-openai \
		--url http://127.0.0.1:3300/openai --env-file data/open-webui-bench-auth.env \
		--api-key-env OPENWEBUI_API_KEY $(BENCH_ARGS)

bench-webui-full:
	python3 scripts/benchmark.py --backend $(BENCH_LABEL)-openwebui-full \
		--url http://127.0.0.1:3300/api --env-file data/open-webui-bench-auth.env \
		--api-key-env OPENWEBUI_API_KEY $(BENCH_ARGS)

versions:
	python3 tools/versions.py sync

check:
	python3 tools/versions.py check
	set -e; for script in scripts/*.sh; do bash -n "$$script"; done
	sh -n docker/strata-entrypoint.sh
	python3 -m py_compile scripts/benchmark.py scripts/benchmark_report.py scripts/check-colibri.py \
		scripts/agent_benchmark.py scripts/openwebui-bench.py scripts/openwebui-bench-auth.py \
		scripts/capture-runtime.py scripts/check-context.py
	python3 -m unittest discover -s tests -v
	$(CHECK_ENV) $(COMPOSE) -f compose.colibri.yaml config --quiet
	$(CHECK_ENV) $(COMPOSE) -f compose.colibri.yaml -f compose.colibri-vulkan.yaml config --quiet
	$(CHECK_ENV) $(COMPOSE) -f compose.strata.yaml config --quiet
	$(CHECK_ENV) $(COMPOSE) -f compose.llama.yaml config --quiet
	$(BENCH_CHECK_ENV) docker compose -p gguf-rocm-bench-ui -f compose.bench-webui.yaml config --quiet
	docker build --check -f docker/colibri.Dockerfile .
	docker build --check -f docker/colibri-vulkan.Dockerfile .

.PHONY: FORCE prepare-strata prepare-colibri prepare-llama build-colibri smoke-colibri \
	bench-colibri bench-strata bench-llama bench-agent check run-llama-api run-strata-api run-colibri-api \
	run-bench-webui auth-bench-webui stop-bench-webui bench-webui-openai bench-webui-full versions \
	run-strata-long run-colibri-long run-qwen36 run-llama-agent smoke-llama-agent
FORCE:
