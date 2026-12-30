# img-sync

使用 [skopeo](https://github.com/containers/skopeo) 将容器镜像同步到国内镜像仓库的项目，基于 GitHub Actions 运行。

## 目录结构

```
.
├── .github/workflows/
│   ├── skopeo-version.yml   # 手动触发，输出当前 skopeo 版本
│   └── sync.yml             # 手动触发，同步镜像并更新 images.txt
├── scripts/
│   └── sync.sh              # 同步脚本
├── images.txt               # 镜像同步清单
└── README.md
```

## 镜像清单

`images.txt` 每行一条记录，共 4 列，以空格或制表符分隔，`#` 开头的行为注释：

```
源镜像  目标镜像  镜像真实时间  镜像hash
```

- 镜像真实时间：优先取镜像 label `org.opencontainers.image.created`，没有则取 config `created`，格式为 UTC ISO8601。
- 镜像hash：源镜像 linux/amd64 单架构 manifest 的 digest，用于判断源镜像是否更新。推送时会先将镜像转为 Docker schema2（`--format v2s2`）以兼容阿里云 ACR 控制台层信息展示，并把 config 的 `created` 改写为真实镜像时间，使 `podman images` 的 CREATED 显示正常；因此目标 manifest digest 和镜像 ID 与源不同，属预期行为。

示例：

```
docker.io/library/nginx:latest  registry.example.cn/library/nginx:latest  2026-12-30T16:00:00Z  sha256:abc...
```

## 流水线

- `skopeo-version.yml`：在 GitHub Actions 页面手动触发（Actions → skopeo version → Run workflow），输出运行环境中的 skopeo 版本。
- `sync.yml`：支持手动触发（Actions → sync images → Run workflow），以及定时触发（每周一 06:00 北京时间，cron `0 22 * * 0` UTC），执行 `scripts/sync.sh`：
  1. 逐行读取 `images.txt`，跳过空行和 `#` 注释；
  2. 仅取 `linux/amd64` 单架构，用 `skopeo inspect --override-os linux --override-arch amd64` 获取该架构 digest，与记录中的 hash 比较，一致则跳过；
  3. hash 不一致时拉取源镜像 amd64 单架构，转为 Docker schema2（v2s2）并将 config `created` 改写为真实镜像时间，再推送到目标镜像；
  4. 更新该行的 hash 和时间为镜像的真实构建时间（优先取 label `org.opencontainers.image.created`，没有则取 config `created`），并提交推送 `images.txt`。

### 凭证说明

- 源镜像：公开仓库无需登录，`skopeo inspect` / `skopeo copy` 直接匿名拉取。
- 目标镜像：上传需要登录，通过 GitHub 仓库 Secrets 配置以下两个变量：

| Secret 名称 | 说明 |
| --- | --- |
| `DEST_USERNAME` | 目标仓库用户名 |
| `DEST_PASSWORD` | 目标仓库密码 / 访问令牌 |

配置路径：GitHub 仓库 → Settings → Secrets and variables → Actions → New repository secret。

工作流通过 `env` 注入，脚本在 `skopeo copy` 时以 `--dest-creds "$DEST_USERNAME:$DEST_PASSWORD"` 传给 skopeo：

```yaml
env:
  DEST_USERNAME: ${{ secrets.DEST_USERNAME }}
  DEST_PASSWORD: ${{ secrets.DEST_PASSWORD }}
```

## 本地使用

```bash
skopeo --version
bash scripts/sync.sh images.txt
```
