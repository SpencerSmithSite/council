#!/usr/bin/env bash
# Fetch the embedding model weights.
#
# Kept out of git deliberately: the file is ~22 MB and the repository already
# carries a 53 MB compressed corpus. It is byte-identical on every fetch, so
# committing it would only add a large blob to history for no benefit.
#
# The same file serves both sides — tools/build_embeddings.py precomputes the
# corpus vectors with it, and the app ships it to encode queries. Document and
# query vectors must come from one model, so do not substitute another.
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/assets/model"
# One commit of the model's repository, and the digests of its two files, so
# that a change upstream can't put another model into an app or the corpus.
REVISION=751bff37182d3f1213fa05d7196b954e230abad9
MODEL_SHA=afdb6f1a0e45b715d0bb9b11772f032c399babd23bfc31fed1c170afc848bdb1
TOKENIZER_SHA=da0e79933b9ed51798a3ae27893d3c5fa4a201126cef75586296df9b4d2c62a0
BASE="https://huggingface.co/Xenova/all-MiniLM-L6-v2/resolve/$REVISION"

digest() {
  { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1
}

matches() {
  [[ -f "$1" && "$(digest "$1")" == "$2" ]]
}

if matches "$DIR/model_quantized.onnx" "$MODEL_SHA" &&
   matches "$DIR/tokenizer.json" "$TOKENIZER_SHA"; then
  echo "Embedding model is already verified in $DIR"
  exit 0
fi

# Use the same cache in every worktree. Verify it as if it came from the
# network, and keep partial files out of both the cache and the app's assets.
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/council/models/$REVISION"
mkdir -p "$DIR"
scratch="$(mktemp -d "$DIR/.fetch-model.XXXXXX")"
trap 'rm -rf "$scratch"' EXIT

fetch() {
  local upstream="$1" name="$2" expected="$3"
  if matches "$DIR/$name" "$expected"; then
    cp "$DIR/$name" "$scratch/$name"
  elif [[ -f "$CACHE/$name" ]] &&
       cp "$CACHE/$name" "$scratch/$name" &&
       matches "$scratch/$name" "$expected"; then
    echo "Using cached $name"
  else
    echo "Downloading $name"
    curl -fsSL -o "$scratch/$name" "$BASE/$upstream"
    if ! matches "$scratch/$name" "$expected"; then
      echo "REFUSED: $name isn't the file this repository was built with." >&2
      exit 1
    fi
  fi
}

cache_file() {
  local name="$1" expected="$2" temporary
  matches "$CACHE/$name" "$expected" && return
  temporary="$(mktemp "$CACHE/.model.XXXXXX")" || return
  if ! (cp "$scratch/$name" "$temporary" && mv -f "$temporary" "$CACHE/$name"); then
    rm -f "$temporary"
  fi
}

fetch onnx/model_quantized.onnx model_quantized.onnx "$MODEL_SHA"
fetch tokenizer.json tokenizer.json "$TOKENIZER_SHA"
if mkdir -p "$CACHE"; then
  cache_file model_quantized.onnx "$MODEL_SHA" || true
  cache_file tokenizer.json "$TOKENIZER_SHA" || true
fi
for file in model_quantized.onnx tokenizer.json; do
  mv -f "$scratch/$file" "$DIR/$file"
done
ls -lh "$DIR"
