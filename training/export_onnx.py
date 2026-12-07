"""Export and benchmark ONNX deployment formats (pre-processed dynamic INT8, FP16, static QDQ INT8).

Usage:
    python -u training/export_onnx.py benchmark models/segformer_v6b_fp32.onnx public/models/segformer_v6b.json
    python -u training/export_onnx.py export models/segformer_b2_v7.pt v7 fp16
"""

from __future__ import annotations

import io
import json
import os
import random
import shutil
import sys
import tempfile
from typing import Dict, List

if sys.modules.get("torchvision") is None:
    sys.modules["torchvision"] = None  # type: ignore[assignment]

os.environ.setdefault("HF_HUB_OFFLINE", "1")

import numpy as np
import onnx
import pyarrow.parquet as pq
from onnxruntime.quantization import (
    CalibrationDataReader,
    CalibrationMethod,
    QuantFormat,
    QuantType,
    quantize_dynamic,
    quantize_static,
)
from onnxruntime.quantization.shape_inference import quant_pre_process
from onnxruntime.transformers import float16
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, ROOT)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import evaluate as E  # noqa: E402
from backend.taxonomy import CLASSES_V3, CLASSES_V8  # noqa: E402

CACHE = os.path.join(ROOT, "datasets_cache")
MODELS = os.path.join(ROOT, "models")
WEB_MODELS = os.path.join(ROOT, "public", "models")

MEAN = np.array([0.485, 0.456, 0.406], dtype=np.float32)
STD = np.array([0.229, 0.224, 0.225], dtype=np.float32)
INPUT = 512


def _preprocess_pv(im: Image.Image, size: int = INPUT) -> np.ndarray:
    w, h = im.size
    s = size / max(w, h)
    nw, nh = max(16, round(w * s)), max(16, round(h * s))
    arr = np.asarray(im.resize((nw, nh), Image.BILINEAR), dtype=np.float32) / 255.0
    pv = ((arr - MEAN) / STD).transpose(2, 0, 1)
    return np.pad(pv, ((0, 0), (0, size - nh), (0, size - nw)), mode="edge")[None].astype(np.float32)


class ThaiCalibrationReader(CalibrationDataReader):
    """Diverse 80-image Thai meal calibration set for static INT8 quantization."""

    def __init__(self, n_samples: int = 80, seed: int = 42) -> None:
        path = os.path.join(CACHE, "thai_sam_train.parquet")
        rows = pq.read_table(path, columns=["image_bytes", "dish", "source"]).to_pylist()
        thai_rows = [r for r in rows if r["source"] == "thai_sam"]
        rng = random.Random(seed)
        by_dish: Dict[str, List[dict]] = {}
        for r in thai_rows:
            by_dish.setdefault(r["dish"], []).append(r)
        picks: List[dict] = []
        dishes = sorted(by_dish.keys())
        rng.shuffle(dishes)
        while len(picks) < n_samples and any(by_dish.values()):
            for d in dishes:
                if by_dish[d]:
                    rng.shuffle(by_dish[d])
                    picks.append(by_dish[d].pop())
                    if len(picks) >= n_samples:
                        break
        self._inputs = [{"pixel_values": _preprocess_pv(Image.open(io.BytesIO(r["image_bytes"])).convert("RGB"))} for r in picks]
        self._idx = 0

    def get_next(self):
        if self._idx >= len(self._inputs):
            return None
        val = self._inputs[self._idx]
        self._idx += 1
        return val

    def rewind(self) -> None:
        self._idx = 0


def _pre_process(fp32_path: str, out_path: str) -> str:
    try:
        quant_pre_process(fp32_path, out_path)
        return out_path
    except Exception as exc:
        print(f"  quant_pre_process default failed ({exc}); retrying skip_symbolic_shape=True", flush=True)
        try:
            quant_pre_process(fp32_path, out_path, skip_symbolic_shape=True)
            return out_path
        except Exception as exc2:
            print(f"  quant_pre_process fallback failed ({exc2}); using raw fp32", flush=True)
            return fp32_path


def _head_node_names(onnx_path: str) -> List[str]:
    m = onnx.load(onnx_path)
    return [n.name for n in m.graph.node if n.name and ("classifier" in n.name or "food_head" in n.name)]


def convert_int8_preproc(fp32_path: str, out_path: str, tmp_dir: str) -> None:
    pre = _pre_process(fp32_path, os.path.join(tmp_dir, "preproc.onnx"))
    quantize_dynamic(pre, out_path, op_types_to_quantize=["MatMul", "Gemm"], weight_type=QuantType.QUInt8)


def convert_fp16(fp32_path: str, out_path: str) -> None:
    m32 = onnx.load(fp32_path)
    m16 = float16.convert_float_to_float16(m32, keep_io_types=True, disable_shape_infer=False)
    onnx.save(m16, out_path)


def convert_int8_static(fp32_path: str, out_path: str, tmp_dir: str) -> None:
    pre = _pre_process(fp32_path, os.path.join(tmp_dir, "preproc_static.onnx"))
    exclude = _head_node_names(pre)
    dr = ThaiCalibrationReader(n_samples=80)
    quantize_static(
        pre,
        out_path,
        dr,
        quant_format=QuantFormat.QDQ,
        op_types_to_quantize=["MatMul", "Gemm", "Conv"],
        per_channel=True,
        activation_type=QuantType.QUInt8,
        weight_type=QuantType.QInt8,
        nodes_to_exclude=exclude,
        calibrate_method=CalibrationMethod.MinMax,
    )


def _eval_thai_metrics(onnx_path: str, meta_path: str) -> Dict[str, object]:
    m = E.Model(onnx_path, meta_path, threads=4)
    thai_cache: list = []
    thai_path = os.path.join(CACHE, "thai_sam_test.parquet")
    fc_path = os.path.join(CACHE, "foodcal_test.parquet")
    th = E.eval_masked_parquet(m, thai_path, _cached=thai_cache)
    thd = E.eval_masked_parquet(m, thai_path, filter_dishes=E.DAILY_THAI_DISHES, _cached=thai_cache)
    fc = E.eval_masked_parquet(m, fc_path)
    return {
        "file": os.path.basename(onnx_path),
        "size_mb": round(os.path.getsize(onnx_path) / 1e6, 2),
        "cpu_ms_median": round(float(np.median(m.ms)), 1),
        "thai_test_mIoU": th["plate_group_mIoU"],
        "thai_test_MAE": th["ratio_211_MAE_pp"],
        "thai_test_med": th["ratio_211_MAE_median_pp"],
        "thai_test_cls_mIoU": th.get("class_mIoU"),
        "thai_daily_mIoU": thd["plate_group_mIoU"],
        "thai_daily_MAE": thd["ratio_211_MAE_pp"],
        "thai_daily_med": thd["ratio_211_MAE_median_pp"],
        "foodcal_mIoU": fc["plate_group_mIoU"],
        "foodcal_MAE": fc["ratio_211_MAE_pp"],
    }


def benchmark(fp32_path: str, meta_path: str) -> None:
    tmp_dir = tempfile.mkdtemp(prefix="kinwhy_onnx_bench_")
    results = []
    try:
        variants = [
            ("int8_preproc", lambda out: convert_int8_preproc(fp32_path, out, tmp_dir)),
            ("fp16", lambda out: convert_fp16(fp32_path, out)),
            ("int8_static_qdq", lambda out: convert_int8_static(fp32_path, out, tmp_dir)),
        ]
        for name, builder in variants:
            out_path = os.path.join(tmp_dir, f"test_{name}.onnx")
            print(f"\n--- Building & evaluating {name} ---", flush=True)
            try:
                builder(out_path)
                res = _eval_thai_metrics(out_path, meta_path)
                res["variant"] = name
                results.append(res)
                print(json.dumps(res, ensure_ascii=False), flush=True)
            except Exception as exc:
                print(f"  {name} FAILED: {exc}", flush=True)
                results.append({"variant": name, "error": str(exc)})
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)
    print("\n=== Export Format Summary ===", flush=True)
    print(json.dumps(results, ensure_ascii=False, indent=2), flush=True)


def export_model(ckpt_path: str, tag: str, fmt: str = "fp16") -> None:
    import torch
    import train_segformer_v3 as T

    os.makedirs(MODELS, exist_ok=True)
    os.makedirs(WEB_MODELS, exist_ok=True)
    sd = torch.load(ckpt_path, map_location="cpu", weights_only=True)
    cls_w = next((v for k, v in sd.items() if k.endswith("classifier.weight")), None)
    n_cls = int(cls_w.shape[0]) if cls_w is not None else len(CLASSES_V3)
    classes = CLASSES_V8 if n_cls == len(CLASSES_V8) else CLASSES_V3
    orig_n = T.NUM_CLASSES
    T.NUM_CLASSES = n_cls
    try:
        model = T.build_model()
    finally:
        T.NUM_CLASSES = orig_n
    model.load_state_dict(sd)
    model.eval()
    fp32_path = os.path.join(MODELS, f"segformer_{tag}_fp32.onnx")
    torch.onnx.export(
        model,
        (torch.randn(1, 3, INPUT, INPUT),),
        fp32_path,
        input_names=["pixel_values"],
        output_names=["seg_logits", "food_logit"],
        opset_version=17,
        dynamo=False,
    )
    print(f"Exported FP32 -> {fp32_path} ({os.path.getsize(fp32_path) / 1e6:.1f} MB)", flush=True)

    tmp_dir = tempfile.mkdtemp(prefix="kinwhy_onnx_exp_")
    try:
        if fmt == "fp16":
            web_name = f"segformer_{tag}_fp16.onnx"
            web_path = os.path.join(WEB_MODELS, web_name)
            convert_fp16(fp32_path, web_path)
        elif fmt == "int8_preproc":
            web_name = f"segformer_{tag}_int8.onnx"
            web_path = os.path.join(WEB_MODELS, web_name)
            convert_int8_preproc(fp32_path, web_path, tmp_dir)
        elif fmt == "int8_static":
            web_name = f"segformer_{tag}_int8q.onnx"
            web_path = os.path.join(WEB_MODELS, web_name)
            convert_int8_static(fp32_path, web_path, tmp_dir)
        else:
            raise ValueError(f"Unknown format: {fmt}")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)

    meta = {
        "file": web_name,
        "version": tag,
        "classes": classes,
        "input": INPUT,
        "output_stride": 4,
        "mean": MEAN.tolist(),
        "std": STD.tolist(),
    }
    meta_path = os.path.join(WEB_MODELS, f"segformer_{tag}.json")
    with open(meta_path, "w", encoding="utf-8") as f:
        json.dump(meta, f, indent=2)
    print(f"Exported browser model -> {web_path} ({os.path.getsize(web_path) / 1e6:.1f} MB)", flush=True)
    print(f"Wrote meta -> {meta_path}", flush=True)


if __name__ == "__main__":
    cmd = sys.argv[1]
    if cmd == "benchmark":
        benchmark(sys.argv[2], sys.argv[3])
    elif cmd == "export":
        export_model(sys.argv[2], sys.argv[3], sys.argv[4] if len(sys.argv) > 4 else "fp16")
    else:
        raise SystemExit(f"Unknown command: {cmd}")
