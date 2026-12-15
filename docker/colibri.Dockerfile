# syntax=docker/dockerfile:1.29.0@sha256:572cebbc2b15e6f84c077742952674889cb63cd5e9b80abdffcbe587b6f19183

# Pinned source shared with the Vulkan build. Keep ROCm's compiler and runtime
# together: a host-built binary can require a newer glibc than the container.
ARG DEBIAN_IMAGE=debian:trixie-slim@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
ARG COLIBRI_REF=3f367b9bd0b426db1856948c0df94219e1b1a0b7
ARG ROCM_IMAGE=hardandheavy/llama-rocm:3.1.0@sha256:e0fc5215c66f3cfd916c3226da4ac4728004a0a9b5b1f23f59a92106da8172d0
FROM ${DEBIAN_IMAGE} AS source
ARG COLIBRI_REF
RUN apt-get update && apt-get install -y --no-install-recommends \
    ca-certificates git \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /src
RUN git init . && git remote add origin https://github.com/JustVugg/colibri.git \
    && git fetch --depth 1 origin "${COLIBRI_REF}" && git checkout --detach FETCH_HEAD

# v2.4.0 cu_xb.cu uses pointer queries absent from the upstream HIP aliases.
# Keep this HIP-only and fail the build if the patch no longer applies.
COPY docker/colibri-hip-pointer.patch /tmp/
RUN git apply /tmp/colibri-hip-pointer.patch

# Reuse the sibling llama-rocm-docker build: it contains the complete ROCm
# compiler/runtime and rocWMMA, so Colibri does not need a second ROCm stack.
# Override ROCM_IMAGE to reproduce with another validated llama-rocm release.
FROM ${ROCM_IMAGE}
ARG HIP_ARCH=gfx1201
ARG COLIBRI_REF
LABEL org.opencontainers.image.title="gguf-rocm-colibri" \
      org.opencontainers.image.version="3.2.0" \
      org.opencontainers.image.source="https://github.com/HardAndHeavy/gguf-rocm-docker" \
      ru.hardandheavy.colibri.revision="${COLIBRI_REF}"
COPY --from=source /src/c/ /app/c/
WORKDIR /app/c
RUN make -j4 colibri glm53 qwen36 qwen38 kimi_k3 ARCH=x86-64-v3 HIP=1 HIP_ARCH="${HIP_ARCH}" \
    && test -x ./colibri && test -x ./glm53 && test -x ./qwen36 && test -x ./qwen38 \
    && test -x ./kimi_k3
# Colibri's resource planner discovers Linux AMD GPUs through rocm-smi, not
# rocminfo. libdrm-dev supplies the unversioned dlopen name used by rocm-smi.
RUN apt-get update && apt-get install -y --no-install-recommends \
    rocm-smi libdrm-dev \
    && rm -rf /var/lib/apt/lists/*
COPY scripts/start-colibri.sh /usr/local/bin/start-colibri
ENV PYTHONUNBUFFERED=1
# A TCP probe stays responsive while the single engine is busy generating. The
# old HTTP probe timed out during valid requests and marked the container sick.
HEALTHCHECK --interval=30s --timeout=5s --start-period=10m --retries=3 \
    CMD python3 -c "import socket; s=socket.create_connection(('127.0.0.1', 8080), 4); s.close()"
EXPOSE 8080
ENTRYPOINT ["bash", "/usr/local/bin/start-colibri"]
CMD []
