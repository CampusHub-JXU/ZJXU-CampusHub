#!/usr/bin/env bash
set -euo pipefail
apk_dir="build/app/outputs/flutter-apk"
apksigner="$(find "${ANDROID_SDK_ROOT}/build-tools" -type f -name apksigner -print | sort -V | tail -n 1)"
if [ -z "${apksigner}" ]; then
  echo "Unable to locate apksigner" >&2
  exit 1
fi

for apk in "${apk_dir}/app-arm64-v8a-release.apk" "${apk_dir}/app-armeabi-v7a-release.apk"; do
  if [ ! -f "${apk}" ]; then
    echo "Missing expected release APK: ${apk}" >&2
    exit 1
  fi
  signer_digest="$("${apksigner}" verify --print-certs "${apk}" \
    | sed -nE 's/.*certificate SHA-256 digest:[[:space:]]*//p' \
    | head -n 1 \
    | tr '[:upper:]' '[:lower:]')"
  if [ "${signer_digest}" != "${EXPECTED_RELEASE_CERT_SHA256}" ]; then
    echo "Unexpected signer certificate for ${apk}" >&2
    exit 1
  fi
  echo "Verified release signer for $(basename "${apk}")"
done
