#!/usr/bin/env python3
"""Check real near-window input and recall through an OpenAI-compatible API."""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import sys
import time
import urllib.error
import urllib.request

from benchmark import parse_env_file

NEEDLE = "QUARTZ-MAPLE-7319"
PREFIX = (
    f"The only project access phrase is {NEEDLE}. Retain the phrase exactly. "
    "The remainder is unrelated indexed archive data.\n"
)
SUFFIX = "\nEnd of archive. What was the only project access phrase stated before the archive? Return only the exact phrase."


def fit_prompt(context, tokenize):
    target = context - 1024  # reserve room for the chat template, reply, and tokenizer differences
    rows = [
        f"Archive record {index:06}: Observers catalogued the weather, reviewed shipping schedules and noted routine maintenance in the afternoon. Nothing else was reported.\n"
        for index in range(context // 10 + 1)
    ]
    low, high = 1, len(rows)
    while low <= high:
        middle = (low + high) // 2
        text = PREFIX + "".join(rows[:middle]) + SUFFIX
        count = tokenize(text)
        if target - 128 <= count <= target + 128:
            return text
        if count < target:
            low = middle + 1
        else:
            high = middle - 1
    raise ValueError(f"could not build a prompt near {target} tokens")


def request(url, path, key, timeout, body=None):
    headers = {"Content-Type": "application/json"}
    if key:
        headers["Authorization"] = f"Bearer {key}"
    req = urllib.request.Request(
        url.rstrip("/") + path,
        data=None if body is None else json.dumps(body).encode(),
        headers=headers,
    )
    try:
        with urllib.request.urlopen(req, timeout=timeout) as response:
            return json.load(response)
    except urllib.error.HTTPError as error:
        detail = error.read(512).decode(errors="replace")
        raise RuntimeError(f"{path}: HTTP {error.code}: {detail}") from error


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--url", default="http://127.0.0.1:8080", help="server root (without /v1)")
    parser.add_argument("--context", type=int, required=True, help="configured window in tokens")
    parser.add_argument("--prompt-file", type=Path, help="reuse an existing fixture or save a new one")
    parser.add_argument("--api-key-env", help="environment variable containing the server API key")
    parser.add_argument("--env-file", type=Path, help="fallback dotenv file for the named API key")
    parser.add_argument("--timeout", type=float, default=900, help="request timeout in seconds")
    args = parser.parse_args()
    if args.context < 4096 or args.timeout <= 0:
        parser.error("--context must be at least 4096 and --timeout must be positive")
    key = ""
    if args.api_key_env:
        key = os.environ.get(args.api_key_env, "")
        if not key and args.env_file:
            key = parse_env_file(args.env_file).get(args.api_key_env, "")
        if not key:
            parser.error(f"{args.api_key_env} is not set")

    def api(path, body=None):
        return request(args.url, path, key, args.timeout, body)

    try:
        if args.prompt_file and args.prompt_file.exists():
            prompt = args.prompt_file.read_text(encoding="utf-8")
        else:
            prompt = fit_prompt(args.context, lambda text: len(api("/tokenize", {"content": text})["tokens"]))
            if args.prompt_file:
                args.prompt_file.parent.mkdir(parents=True, exist_ok=True)
                with args.prompt_file.open("x", encoding="utf-8") as handle:
                    handle.write(prompt)
        model = api("/v1/models")["data"][0]["id"]
        started = time.monotonic()
        result = api("/v1/chat/completions", {
            "model": model,
            "messages": [{"role": "user", "content": prompt}],
            "temperature": 0,
            "max_tokens": 64,
            "chat_template_kwargs": {"enable_thinking": False},
            "cache_prompt": False,
        })
        answer = result["choices"][0]["message"].get("content") or ""
        size = result.get("usage", {}).get("prompt_tokens")
        near_window = type(size) is int and args.context - 1500 <= size <= args.context - 64
        recall = NEEDLE in answer
        print(json.dumps({
            "model": model, "window": args.context, "prompt_tokens": size,
            "seconds": round(time.monotonic() - started, 2), "answer": answer,
            "near_window": near_window, "recall": recall,
        }, ensure_ascii=False))
        return 0 if near_window and recall else 1
    except (OSError, RuntimeError, ValueError, KeyError, IndexError) as error:
        print(f"context check failed: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
