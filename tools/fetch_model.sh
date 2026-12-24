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

mkdir -p "$DIR"
echo "fetching all-MiniLM-L6-v2 (quantized) -> $DIR"
digest() {
  { sha256sum "$1" 2>/dev/null || shasum -a 256 "$1"; } | cut -d' ' -f1
}
# Fetched beside its place, and both moved in once both are whole and checked:
# half a file under the real name is taken for the model by everything that
# looks for it, and a model beside another's tokenizer gives wrong vectors.
fetch() {
  curl -fsSL -o "$DIR/$2.part" "$BASE/$1"
  if [ "$(digest "$DIR/$2.part")" != "$3" ]; then
    rm -f "$DIR/$2.part"
    echo "REFUSED: $2 isn't the file this repository was built with." >&2
    exit 1
  fi
}
fetch onnx/model_quantized.onnx model_quantized.onnx "$MODEL_SHA"
fetch tokenizer.json tokenizer.json "$TOKENIZER_SHA"
for file in model_quantized.onnx tokenizer.json; do
  mv "$DIR/$file.part" "$DIR/$file"
done
ls -lh "$DIR"
