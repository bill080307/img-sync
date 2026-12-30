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

# 输出两行：第一行 amd64 单架构 manifest digest，第二行真实镜像时间
# digest 取自源 index 中 linux/amd64 条目（单架构镜像则直接对 manifest 求 sha256），
# 与同步后目标镜像的 manifest digest 一致
# 真实时间优先取 label org.opencontainers.image.created，否则取 config created
inspect_src() {
  local ref="$1" raw_file meta_json
  raw_file="$(mktemp)"
  if ! skopeo inspect --raw "docker://$ref" > "$raw_file"; then
    rm -f "$raw_file"
    return 1
  fi
  if ! meta_json="$(skopeo inspect --override-os "$PLATFORM_OS" --override-arch "$PLATFORM_ARCH" "docker://$ref")"; then
    rm -f "$raw_file"
    return 1
  fi
  python3 - "$raw_file" "$meta_json" "$PLATFORM_OS" "$PLATFORM_ARCH" <<'PY'
import hashlib, json, sys

raw = open(sys.argv[1], "rb").read()
d = json.loads(raw)
digest = None
if isinstance(d, dict) and "manifests" in d:
    for m in d["manifests"]:
        p = m.get("platform") or {}
        if p.get("os") == sys.argv[3] and p.get("architecture") == sys.argv[4]:
            digest = m.get("digest")
            break
if not digest:
    digest = "sha256:" + hashlib.sha256(raw).hexdigest()

meta = json.loads(sys.argv[2])
labels = meta.get("Labels") or {}
print(digest)
print(labels.get("org.opencontainers.image.created") or meta.get("Created") or "")
PY
  local rc=$?
  rm -f "$raw_file"
  return "$rc"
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
  if ! src_info="$(inspect_src "$src")"; then
    echo "    failed to inspect source: $src" >&2
    failed=1
    printf '%s\n' "$line" >> "$TMP"
    continue
  fi
  mapfile -t fields <<< "$src_info"
  src_digest="${fields[0]:-}"
  raw_time="${fields[1]:-}"
  new_time="$raw_time"
  if [[ -n "$new_time" ]]; then
    new_time="$(date -u -d "$new_time" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || printf '%s' "$new_time")"
  else
    new_time="$img_time"
  fi

  if [[ "$src_digest" == "$img_hash" ]]; then
    if [[ "$new_time" != "$img_time" ]]; then
      echo "    hash unchanged, update image time: $img_time -> $new_time"
      printf '%s %s %s %s\n' "$src" "$dst" "$new_time" "$src_digest" >> "$TMP"
      changed=1
    else
      echo "    hash unchanged ($src_digest), skip"
      printf '%s\n' "$line" >> "$TMP"
    fi
    continue
  fi

  echo "    hash changed: $img_hash -> $src_digest, copying to $dst"
  # 强制 Docker schema2 (v2s2) 格式，兼容阿里云 ACR 控制台层信息展示
  copy_args=(--override-os "$PLATFORM_OS" --override-arch "$PLATFORM_ARCH" --format v2s2)
  if [[ -n "$DEST_USERNAME" && -n "$DEST_PASSWORD" ]]; then
    copy_args+=(--dest-creds "$DEST_USERNAME:$DEST_PASSWORD")
  fi
  if ! skopeo copy "${copy_args[@]}" "docker://$src" "docker://$dst"; then
    echo "    copy failed: $src -> $dst" >&2
    failed=1
    printf '%s\n' "$line" >> "$TMP"
    continue
  fi

  printf '%s %s %s %s\n' "$src" "$dst" "$new_time" "$src_digest" >> "$TMP"
  changed=1
done < "$FILE"

if [[ "$changed" -eq 1 ]]; then
  mv "$TMP" "$FILE"
  echo "images.txt updated"
else
  echo "no changes"
fi

exit "$failed"
