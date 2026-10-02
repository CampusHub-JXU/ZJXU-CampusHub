#!/usr/bin/env python3
"""Static guards for the release workflow (single source of truth).

Called from both `.github/workflows/ci.yml` (job `workflow-smoke`) and
`tools/ci_test.ps1` so the two entry points can no longer drift apart.
Run from anywhere; paths resolve relative to the repository root.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
WORKFLOW = ROOT / ".github" / "workflows" / "release-to-public-github.yml"
APP_GRADLE = ROOT / "android" / "app" / "build.gradle.kts"

# (pattern, failure message) - every pattern must match the workflow.
REQUIRED = [
    (r"PUBLIC_GH_REPO:\s*ZJXU-CampusHub", "Release workflow does not target FHfanshu/ZJXU-CampusHub"),
    (r"PUBLIC_TARGET_BRANCH:\s*main", "Release workflow does not target the public main branch"),
    (r"gh release upload", "Release workflow does not upload an APK to a GitHub release"),
    (r"Release tag must match vX\.Y\.Z", "Release workflow does not validate the release tag format"),
    (r"EXPECTED_RELEASE_CERT_SHA256:", "Release workflow does not pin the expected release certificate"),
    (r"apksigner.*verify --print-certs", "Release workflow does not verify the APK signing certificate"),
    (r"Missing required release secrets", "Release workflow does not guard required release secrets"),
    (r"R8 removed ai\.onnxruntime\.TensorInfo", "Release workflow lost the ORT R8 dex gate"),
    (r"jni_classes=\"TensorInfo OnnxTensor OnnxValue OrtException SequenceInfo MapInfo OnnxMap OnnxSequence "
     r"OnnxSparseTensor OnnxModelMetadata NodeInfo\"",
     "Release workflow lost the full ORT JNI class list in the dex gate"),
    (r"lib/\$\{abi\}/libonnxruntime4j_jni\.so", "Release workflow no longer checks the ORT JNI library is packaged"),
    (r"assets/captcha_ocr/common_old_alnum\.ort", "Release workflow no longer checks the .ort captcha model is packaged"),
    (r"ORT_MINIMAL_LIB_MAX_KIB:\s*\"\d+\"", "Release workflow lost the minimal ORT native size ceiling"),
    (r"FHfanshu/shuatipwa", "Release workflow does not checkout the Shuati PWA source"),
    (r"sync_shuati_pwa\.ps1", "Release workflow does not sync the Shuati PWA before build"),
]

# (pattern, failure message) - none of these may match the workflow.
FORBIDDEN = [
    (r"using debug signing|请先卸载旧版本", "Release workflow still allows a destructive or incompatible upgrade path"),
    (r"GITEE_TOKEN|GITEE_REPO|gitee\.com", "Release workflow still contains Gitee publishing references"),
]


def main() -> int:
    if not WORKFLOW.is_file():
        print(f"Missing release workflow: {WORKFLOW}", file=sys.stderr)
        return 1
    content = WORKFLOW.read_text(encoding="utf-8")
    errors: list[str] = []
    for pattern, message in REQUIRED:
        if not re.search(pattern, content):
            errors.append(message)
    for pattern, message in FORBIDDEN:
        if re.search(pattern, content):
            errors.append(message)
    if not APP_GRADLE.is_file() or "Release signing is required" not in APP_GRADLE.read_text(encoding="utf-8"):
        errors.append("android/app/build.gradle.kts lost the release signing guard")
    if errors:
        for message in errors:
            print(message, file=sys.stderr)
        return 1
    print("release workflow checks ok")
    return 0


if __name__ == "__main__":
    sys.exit(main())
