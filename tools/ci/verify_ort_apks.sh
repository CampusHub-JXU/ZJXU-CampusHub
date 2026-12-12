#!/usr/bin/env bash
set -euo pipefail
apk_dir="build/app/outputs/flutter-apk"
jni_classes="TensorInfo OnnxTensor OnnxValue OrtException SequenceInfo MapInfo OnnxMap OnnxSequence OnnxSparseTensor OnnxModelMetadata NodeInfo"
max_ort_lib_bytes=$((ORT_MINIMAL_LIB_MAX_KIB * 1024))
for abi in arm64-v8a armeabi-v7a; do
  apk="${apk_dir}/app-${abi}-release.apk"
  if [ ! -f "${apk}" ]; then
    echo "Missing expected release APK: ${apk}" >&2
    exit 1
  fi
  dex_dir="$(mktemp -d)"
  unzip -o -q "${apk}" 'classes*.dex' -d "${dex_dir}"
  if ! grep -a -q 'Lai/onnxruntime/TensorInfo;' "${dex_dir}"/classes*.dex; then
    echo "R8 removed ai.onnxruntime.TensorInfo from $(basename "${apk}"); captcha OCR would SIGABRT at runtime." >&2
    rm -rf "${dex_dir}"
    exit 1
  fi
  for cls in ${jni_classes}; do
    if ! grep -a -q "Lai/onnxruntime/${cls};" "${dex_dir}"/classes*.dex; then
      echo "R8 removed ai.onnxruntime.${cls} from $(basename "${apk}"); ORT JNI resolves it by name." >&2
      rm -rf "${dex_dir}"
      exit 1
    fi
  done
  rm -rf "${dex_dir}"
  listing="$(unzip -l "${apk}")"
  for entry in "lib/${abi}/libonnxruntime.so" "lib/${abi}/libonnxruntime4j_jni.so" "assets/captcha_ocr/common_old_alnum.ort" "assets/captcha_ocr/charset_alnum.txt"; do
    if ! grep -q " ${entry}\$" <<<"${listing}"; then
      echo "Missing ${entry} in $(basename "${apk}"); captcha OCR cannot load." >&2
      exit 1
    fi
  done
  if grep -q "assets/captcha_ocr/common_old\.onnx\$" <<<"${listing}"; then
    echo "$(basename "${apk}") still ships common_old.onnx; the minimal ORT can only load the .ort model." >&2
    exit 1
  fi
  ort_lib_bytes="$(awk -v e="lib/${abi}/libonnxruntime.so" '$4 == e { print $1 }' <<<"${listing}")"
  if [ "${ort_lib_bytes}" -gt "${max_ort_lib_bytes}" ]; then
    echo "lib/${abi}/libonnxruntime.so is ${ort_lib_bytes} bytes (> ${max_ort_lib_bytes}); the full ONNX Runtime came back instead of the minimal build." >&2
    exit 1
  fi
  echo "ONNX Runtime JNI classes, minimal native libs (${ort_lib_bytes} bytes) and .ort model present in $(basename "${apk}")"
done
