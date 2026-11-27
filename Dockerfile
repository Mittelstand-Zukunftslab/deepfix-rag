# Product API (FastAPI in src/deepfix_rag/api).
# Build context is the repository root: docker build -t deepfix-api .

# Pinned to the uv that wrote uv.lock's `revision`, so a builder upgrade cannot
# make the lock look out of sync with the tool that reads it.
FROM ghcr.io/astral-sh/uv:0.9.30-python3.12-bookworm

WORKDIR /app

RUN apt-get update \
    && apt-get install -y --no-install-recommends bash git curl ca-certificates \
    && rm -rf /var/lib/apt/lists/*

ENV UV_COMPILE_BYTECODE=1 \
    UV_LINK_MODE=copy \
    UV_PROJECT_ENVIRONMENT=/app/.venv \
    VIRTUAL_ENV=/app/.venv \
    UV_TORCH_BACKEND=cpu \
    PATH="/app/.venv/bin:${PATH}"

# uv sync --frozen installs the lockfile's PyPI torch, which on Linux pulls the
# CUDA stack. uv 0.9 only accepts --torch-backend on pip/tool installs, so drop
# those packages from the export and install the CPU wheel instead.
COPY pyproject.toml uv.lock README.md LICENSE ./
RUN uv venv "$VIRTUAL_ENV" \
    && uv export --frozen --no-emit-project --no-hashes -o /tmp/requirements.txt \
    && grep -Ev '^(torch|triton|cuda-bindings|cuda-toolkit|nvidia-)' /tmp/requirements.txt > /tmp/requirements.cpu.txt \
    && uv pip install -r /tmp/requirements.cpu.txt \
    && uv pip install --torch-backend cpu 'torch==2.14.0+cpu'

COPY src ./src
RUN uv pip install --no-deps -e .
COPY configs ./configs
COPY scripts ./scripts
# skill_path() is parents[2] of this editable install (/app/src/deepfix_rag/...),
# so the prompt looks for /app/.agents/skills. Copy that tree; do not duplicate it.
COPY .agents ./.agents

ENV PYTHONUNBUFFERED=1 \
    PRODUCT_DATA_DIR=/data/product \
    WORKSPACE_DIR=/data/workspace

RUN mkdir -p /data/product /data/workspace

EXPOSE 8000

HEALTHCHECK --interval=15s --timeout=5s --start-period=90s --retries=5 \
    CMD curl -f http://127.0.0.1:8000/health

# One worker: SQLite, the index writer, and the scheduler assume a single process.
CMD ["uvicorn", "deepfix_rag.api.app:app", "--host", "0.0.0.0", "--port", "8000"]
