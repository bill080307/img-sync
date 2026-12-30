# img-sync

使用 [skopeo](https://github.com/containers/skopeo) 将容器镜像同步到国内镜像仓库的项目，基于 GitHub Actions 运行。

## 目录结构

```
.
├── .github/workflows/
│   └── skopeo-version.yml   # 手动触发，输出当前 skopeo 版本
├── images.txt               # 镜像同步清单
└── README.md
```

## 镜像清单

`images.txt` 每行一条记录，共 4 列，以空格或制表符分隔，`#` 开头的行为注释：

```
源镜像  目标镜像  镜像时间  镜像hash
```

示例：

```
docker.io/library/nginx:latest  registry.example.cn/library/nginx:latest  2026-12-30T16:00:00Z  sha256:abc...
```

## 流水线

- `skopeo-version.yml`：在 GitHub Actions 页面手动触发（Actions → skopeo version → Run workflow），输出运行环境中的 skopeo 版本。

## 本地使用

```bash
skopeo --version
```
