#!/usr/bin/env bash
set -euo pipefail

for p in /venv/main/bin /opt/conda/bin; do
  if [[ -d "$p" && ":$PATH:" != *":$p:"* ]]; then
    export PATH="$p:$PATH"
  fi
done

cd "$(dirname "$0")/.."
mkdir -p models datasets_cache

echo "=== GPU & Environment ==="
nvidia-smi
which python pip
python -c "import torch; print('PyTorch:', torch.__version__, 'CUDA:', torch.cuda.is_available(), 'BF16:', torch.cuda.is_bf16_supported() if torch.cuda.is_available() else False)"

echo "=== Installing lightweight dependencies ==="
python -m pip install -q --upgrade transformers pyarrow opencv-python-headless pillow huggingface_hub

echo "=== Checking datasets_cache ==="
REQ_FILES=(
  "datasets_cache/compiled_v8_train.parquet"
  "datasets_cache/thai_sam_val.parquet"
  "datasets_cache/foodseg103_val.parquet"
  "datasets_cache/tiny_imagenet_val.parquet"
  "datasets_cache/tiny_nonfood_ids.json"
)
for f in "${REQ_FILES[@]}"; do
  if [[ ! -f "$f" ]]; then
    echo "ERROR: Missing required file $f"
    exit 1
  fi
done

OPT_FILES=(
  "datasets_cache/thai_sam_test.parquet"
  "datasets_cache/foodcal_test.parquet"
  "datasets_cache/uecfoodpix_val.parquet"
)
for f in "${OPT_FILES[@]}"; do
  if [[ ! -f "$f" ]]; then
    echo "WARN: Optional benchmark missing ($f) — final eval will skip it."
  fi
done

VRAM_MB=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | head -n 1 | tr -d ' ')
if [[ -z "${BATCH_SIZE:-}" ]]; then
  if (( VRAM_MB >= 40000 )); then
    export BATCH_SIZE=16 GRAD_ACCUM=1 GRAD_CKPT=0
  elif (( VRAM_MB >= 20000 )); then
    export BATCH_SIZE=8 GRAD_ACCUM=2 GRAD_CKPT=0
  elif (( VRAM_MB >= 14000 )); then
    export BATCH_SIZE=4 GRAD_ACCUM=4 GRAD_CKPT=0
  else
    export BATCH_SIZE=2 GRAD_ACCUM=8 GRAD_CKPT=1
  fi
fi

export HF_HUB_OFFLINE="${HF_HUB_OFFLINE:-0}"
export EPOCHS="${EPOCHS:-10}"
export INPUT_SIZE="${INPUT_SIZE:-640}"
export RUN_TAG="${RUN_TAG:-v8_teacher}"

echo "Config: BATCH_SIZE=${BATCH_SIZE} GRAD_ACCUM=${GRAD_ACCUM} GRAD_CKPT=${GRAD_CKPT:-0} EPOCHS=${EPOCHS} INPUT_SIZE=${INPUT_SIZE} RUN_TAG=${RUN_TAG}"
python -u training/train_segformer_b5_teacher.py check
python -u training/train_segformer_b5_teacher.py train 2>&1 | tee "models/train_b5_${RUN_TAG}.log"
