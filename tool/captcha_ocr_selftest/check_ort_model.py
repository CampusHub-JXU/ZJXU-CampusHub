"""ORT 1.28 can load the model the plugin ships.

The iOS build pins ONNX Runtime 1.28.0 (the newest Apple binary that is still
downloadable, see `ios/campus_captcha_ocr/Package.swift`), while the `.ort` file
was exported by ORT 1.30.0 (`tools/ocr_slim/make_variants.py`). ORT format is not
guaranteed to be readable across versions, so this check loads the exact shipped
file with the exact pinned runtime and runs one inference with the shape the
plugin sends. It must fail loudly if either side moves.

Usage:
    python check_ort_model.py <path to common_old_alnum.ort>
"""

import sys

import numpy as np
import onnxruntime as ort

EXPECTED_CLASSES = 63  # blank + 62 ASCII alphanumerics
INPUT_WIDTH = 213  # a 200x60 captcha normalises to max(1, 200 * 64 / 60)


def main() -> int:
    if len(sys.argv) != 2:
        print("usage: check_ort_model.py <model.ort>")
        return 2
    model_path = sys.argv[1]

    print("onnxruntime", ort.__version__)
    if not ort.__version__.startswith("1.28."):
        print("error: this check must run against the pinned ORT 1.28.x runtime")
        return 1

    options = ort.SessionOptions()
    options.intra_op_num_threads = 1
    options.inter_op_num_threads = 1
    try:
        session = ort.InferenceSession(
            model_path, sess_options=options, providers=["CPUExecutionProvider"]
        )
    except Exception as error:  # noqa: BLE001 - any failure is a hard failure
        print("error: ORT 1.28 cannot load the shipped .ort file:", type(error).__name__)
        print(str(error)[:2000])
        return 1

    inputs = session.get_inputs()
    outputs = session.get_outputs()
    if len(inputs) != 1 or len(outputs) != 1:
        print(f"error: expected 1 input / 1 output, got {len(inputs)} / {len(outputs)}")
        return 1

    rng = np.random.default_rng(20261213)
    tensor = rng.random((1, 1, 64, INPUT_WIDTH), dtype=np.float32)
    logits = session.run(None, {inputs[0].name: tensor})[0]

    # ddddocr's output is time-major (T, 1, C); the plugin reads it that way.
    if logits.ndim != 3 or logits.shape[1] != 1 or logits.shape[2] != EXPECTED_CLASSES:
        print(f"error: unexpected output shape {logits.shape}")
        return 1
    frames = logits.shape[0]
    if frames <= 0 or frames > INPUT_WIDTH * 4:
        print(f"error: unexpected frame count {frames} for width {INPUT_WIDTH}")
        return 1

    print(f"ok: loaded and ran, output shape {logits.shape}, dtype {logits.dtype}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
