# LiteJM

轻量级、纯客户端无服务端的第三方 JM 漫画阅读器（基于 Flutter / Dart，面向 Android / iOS / HarmonyOS NEXT / Web 预览）。

## 当前已实现功能（第一档核心版）

- **发现页**：首页推荐（`/promote` 与 `/promote_list` 查看全部）、最新更新（`/latest`）、连载专题（`/serialization`）、每周必看（`/week` 与 `/week/filter`）、随机推荐（`/random_recommend`）
- **分类与排行**：全部分类与日/周/月/总榜多维筛选（`/categories/filter`）、标签索引墙（`/categories`）
- **搜索**：热门搜索词（`/hot_tags`）、本地搜索历史、关键词筛选、JM 编号（纯数字 / `JMxxxxxx` / 链接）直达跳转
- **漫画详情与社区**：元信息、作者/作品/角色/标签联动搜索、分话列表、相关推荐、评论区浏览与回复/发表（`/forum` / `/comment`）、收藏与点赞（`/favorite` / `/like`）
- **零重编码拼图阅读器**：优先单请求 `/comic_read`（自动兜底 `/chapter` + `/chapter_view_template`）、GPU Canvas 实时无重编码切片还原、条漫垂直滚动与单页翻页双模式、缩放、后台预加载、键盘翻页与断点续读
- **书架与账号**：本地精确阅读历史（记录话数与页码）、官方云端收藏夹与分组管理（`/favorite_folder`）、章节离线缓存、账号登录与每日签到（`/daily_chk`）
- **防失联网络与视觉**：启动自动拉取官方最新 API 域名（`newsvr-2025.txt`）与动态图床（`/setting?t=`）、一键并发测速自动选优、自定义域名与独立代理配置、深色墨黑与浅色纸张双主题、封面隐私模糊开关

## 本地浏览器预览

移动端原生编译时全量直连 JM 官方接口，无需任何服务端；在桌面浏览器预览时由于浏览器 CORS 限制，可通过仓库内置的本地同源预览脚本启动：

```bash
flutter build web --release
dart run tool/web_preview_server.dart --port=8788
```

随后打开 `http://127.0.0.1:8788` 即可完整预览并交互。

## 校验与构建

```bash
flutter analyze
flutter test
flutter build web --release
flutter build apk --debug
```
