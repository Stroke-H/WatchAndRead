# 分享池与评论服务

这份代码是 App 与 MySQL 之间的 HTTPS 服务。数据库口令不进入 App、Info.plist 或源码。具体部署请按下方说明配置环境变量与反向代理（本地调试仅允许 `localhost` / `127.0.0.1`）。

## 数据设计

保留 `idea` 存分享内容，新增 `idea_comments`，不在原记录中拼接评论数组。这是“一条分享对应多条评论”的关系；评论可以独立分页、回复与删除。类似 Discourse 的帖子/回复关系可参考其[官方说明](https://meta.discourse.org/t/topics-vs-posts-vs-replies/304117/2)。外键与索引按 [MySQL 官方说明](https://dev.mysql.com/doc/refman/8.0/en/create-table-foreign-keys.html)设计。

`idea` 原有字段映射：

| 数据库字段 | 来源 |
| --- | --- |
| `userName` | 分享时的昵称，1～30 字；App 本地记忆，下次可直接复用或修改 |
| `novel` | 小说书名；原 INT 已改为 VARCHAR(255) |
| `idea` | 章节感言，1～5000 字；与对分享的评论区分 |
| `time` | 服务端写入的 UTC 分享时间，App 按本地时区展示 |

新增 `public_id` 作为跨设备稳定 ID 和重试去重键，`client_id` 为匿名设备身份；同时保存 `quote_text`（摘录）、`chapter_title`、`book_author`、`theme_name`，保证其他设备能够还原分享页。

`idea_comments`：自增 `id`，去重用 `public_id`，关联分享的 `idea_id`，回复关系 `parent_id`，作者身份 `client_id`，昵称 `user_name`，正文 `content`，UTC 时间 `created_at`，软删除时间 `deleted_at`。按 `(idea_id,id)` 游标分页，每次 30 条；回复仍属于同一分享。删除后清空正文、保留关系并显示“该评论已删除”。

`share_pool_clients` 保存匿名身份和 token 的 SHA-256 摘要。App 在钥匙串保存原 token；昵称只是显示名，不是账号，也不作为删除权限依据。此版本没有跨设备账号恢复，同一昵称不代表同一用户。

## 运行与部署

需要 Python 3.11+，MySQL 5.7+，一个可配置 HTTPS 的域名及服务器访问权限。建议服务与数据库部署在同一主机，数据库连接走 localhost；远程数据库连接必须提供可信 CA（`DB_SSL_CA`）。

1. 将本目录放到 `/opt/watchandread-sharepool`，创建专用系统用户 `watchandread`。
2. 创建虚拟环境并安装：

```sh
python3 -m venv .venv
.venv/bin/pip install -r requirements.txt
```

3. 按 `.env.example` 将服务端环境变量放在 `/etc/watchandread-sharepool.env`，限制为管理员可读；配置真实数据库账号。不要将此文件提交到仓库。生产运行账号仅需对相关表 SELECT / INSERT / UPDATE；结构迁移单独使用有 DDL 权限的账号。
4. 首次部署先备份数据库，再从已配置环境变量的终端执行 `.venv/bin/python migrate.py`。本次已经对用户提供的数据库执行过；脚本可重复执行，不删除原记录。MySQL DDL 会自动提交，不能靠事务回滚撤销结构迁移。
5. 安装随附 systemd 单元。它只监听本机 8080。按 `Caddyfile.example` 配置实际域名和 TLS，再启动服务。反向代理和 API 应在同一主机；仅信任来自 127.0.0.1 的转发地址。
6. 在 Xcode App target 的 Debug / Release Build Settings 增加用户自定义项 `SHARE_POOL_API_BASE_URL`，值为实际 HTTPS 域名，例如 `https://share.your-domain.example`。Info.plist 会展开 `$(SHARE_POOL_API_BASE_URL)`。不用把 3306 端口当作 HTTP 接口。

URLSession 使用 HTTPS；未放宽 App 的 ATS 配置。参见 [Apple ATS 文档](https://developer.apple.com/documentation/security/preventing-insecure-network-connections)。

## API

- `POST /v1/session`：首次建立匿名身份，返回 `token`。同一设备后续复用。
- `GET /v1/shares`：最新 100 条公开分享，App 缓存后随机捞取；旧本地示例不自动上传。
- `POST /v1/shares`：`id,userName,novel,idea,quoteText,chapterTitle,author,themeName`。同一 ID 重试返回已有记录；提交成功后 App 才播放入池动画。
- `GET /v1/shares/{UUID}/comments?before={id}&limit=30`：倒序游标分页。
- `POST /v1/shares/{UUID}/comments`：`id,userName,content,parentID?`；正文 1～2000 字。
- `DELETE /v1/shares/{UUID}/comments/{id}`：仅原匿名作者可删除。
- `GET /health`：进程存活检查，不查询数据库。

除建身份与健康检查外，均需要 `Authorization: Bearer <token>`。SQL 使用参数绑定；写入按身份行锁串行检查频率，每分钟最多 3 条分享、10 条评论。首次身份创建额外按来源地址限频。请求体最大 64 KiB。设备匿名身份只提供归属控制，不等于真人验证或账号登录。

## 已做检查与待验证

- 在真实 MySQL 的可回滚事务内跑通分享字段映射、分享/评论重复请求去重、冲突保护、评论回复、游标分页、作者删除权限、空评论拒绝和鉴权；所有联调写入已经回滚。
- iOS 目标编译检查。
- 新评论 sheet 使用系统语义色和原生材质，接入全局自适应刷新；分享编辑页补接刷新机制。
- 已完成基础局域网 HTTP 与 iOS 客户端联调；公网 HTTPS 部署前需自行配置域名、TLS 与 `SHARE_POOL_API_BASE_URL`。
- 点赞已升级为服务端按匿名身份去重的统计；收藏仍为本机行为。

## 书页堆叠浏览接口（V15）

新增 `idea_likes` 表（分享 ID + 匿名身份唯一），点赞由 `PUT /v1/shares/{UUID}/like` 设置 `liked` 布尔值，重复请求幂等。全池候选从 `GET /v1/shares/ids` 分页读取，单张正文从 `GET /v1/shares/{UUID}` 获取。原列表仍限制最新 100 条，但滑动会话不使用这个限制。

服务账号对 `idea_likes` 仅需 SELECT / INSERT / UPDATE。
