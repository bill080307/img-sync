#!/usr/bin/env bash
set -euo pipefail

# 逐行同步 images.txt 中的镜像：
# 源镜像 目标镜像 镜像时间 镜像hash
# - hash 一致：跳过
# - hash 不一致：skopeo copy 源 -> 目标，并更新该行的 hash 与时间

FILE="${1:-images.txt}"
# 源镜像无需登录；目标仓库上传需要 DEST_USERNAME + DEST_PASSWORD
DEST_USERNAME="${DEST_USERNAME:-}"
DEST_PASSWORD="${DEST_PASSWORD:-}"

if [[ ! -f "$FILE" ]]; then
  echo "file not found: $FILE" >&2
  exit 1
fi

TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
changed=0
failed=0

# 只同步 linux/amd64 单架构
PLATFORM_OS="linux"
PLATFORM_ARCH="amd64"

digest_of() {
  local ref="$1"
  skopeo inspect --override-os "$PLATFORM_OS" --override-arch "$PLATFORM_ARCH" \
    --format '{{.Digest}}' "docker://$ref"
}

while IFS= read -r line || [[ -n "$line" ]]; do
  trimmed="${line#"${line%%[![:space:]]*}"}"
  if [[ -z "$trimmed" || "$trimmed" == \#* ]]; then
    printf '%s\n' "$line" >> "$TMP"
    continue
  fi

  read -r src dst img_time img_hash _ <<< "$line"
  if [[ -z "${src:-}" || -z "${dst:-}" || -z "${img_hash:-}" ]]; then
    echo "skip invalid line: $line"
    printf '%s\n' "$line" >> "$TMP"
    continue
  fi

  echo "==> $src"
  if ! src_digest="$(digest_of "$src")"; then
    echo "    failed to inspect source: $src" >&2
    failed=1
    printf '%s\n' "$line" >> "$TMP"
    continue
  fi

  if [[ "$src_digest" == "$img_hash" ]]; then
    echo "    hash unchanged ($src_digest), skip"
    printf '%s\n' "$line" >> "$TMP"
    continue
  fi

  echo "    hash changed: $img_hash -> $src_digest, copying to $dst"
  copy_args=(--override-os "$PLATFORM_OS" --override-arch "$PLATFORM_ARCH")
  if [[ -n "$DEST_USERNAME" && -n "$DEST_PASSWORD" ]]; then
    copy_args+=(--dest-creds "$DEST_USERNAME:$DEST_PASSWORD")
  fi
  if ! skopeo copy "${copy_args[@]}" "docker://$src" "docker://$dst"; then
    echo "    copy failed: $src -> $dst" >&2
    failed=1
    printf '%s\n' "$line" >> "$TMP"
    continue
  fi

  now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf '%s %s %s %s\n' "$src" "$dst" "$now" "$src_digest" >> "$TMP"
  changed=1
done < "$FILE"

if [[ "$changed" -eq 1 ]]; then
  mv "$TMP" "$FILE"
  echo "images.txt updated"
else
  echo "no changes"
fi

exit "$failed"
