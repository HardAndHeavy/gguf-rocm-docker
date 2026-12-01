# syntax=docker/dockerfile:1.29.0@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# Pinned upstream; the stock slim image builds only the GLM CPU engine.
ARG DEBIAN_IMAGE=debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
ARG COLIBRI_REF=e479104ae01bdc40ce81e675299b1d230891b321
FROM ${DEBIAN_IMAGE} AS build
ARG COLIBRI_REF
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git build-essential libvulkan-dev glslc \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
RUN git init . && git remote add origin https://github.com/JustVugg/colibri.git \
    && git fetch --depth 1 origin "${COLIBRI_REF}" && git checkout --detach FETCH_HEAD
# Zen 2 supports x86-64-v3. Do not bake the build host's native ISA into the image.
RUN make -C c -j2 colibri glm53 qwen36 qwen38 kimi_k3 ARCH=x86-64-v3 VK=1 \
    && test -x c/colibri && test -x c/glm53 && test -x c/qwen36 && test -x c/qwen38 \
    && test -x c/kimi_k3

FROM ${DEBIAN_IMAGE}
ARG COLIBRI_REF
LABEL org.opencontainers.image.title="gguf-rocm-colibri" \
      org.opencontainers.image.version="3.1.0" \
      org.opencontainers.image.source="https://github.com/HardAndHeavy/gguf-rocm-docker" \
      ru.hardandheavy.colibri.revision="${COLIBRI_REF}"
RUN apt-get update && apt-get install -y --no-install-recommends \
    python3 libgomp1 libvulkan1 mesa-vulkan-drivers ca-certificates rocm-smi \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app/c
# Keep Python helpers, engine binaries and shaders together as upstream expects.
COPY --from=build /src/c/ /app/c/
COPY scripts/start-colibri.sh /usr/local/bin/start-colibri
ENV PYTHONUNBUFFERED=1
EXPOSE 8080
ENTRYPOINT ["bash", "/usr/local/bin/start-colibri"]
