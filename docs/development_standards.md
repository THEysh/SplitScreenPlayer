# 开发设计规范（SplitScreenPlayer）

版本 1.0 · 适用：所有新增 / 修改代码；每次交付逐项自检。

## 1. 分层与模块边界

- 依赖方向：`features/` → `providers/` → `core/services/` → `core/models/`；`core/` 不反向依赖上层。
- 解析器实现 `core/services/resolvers/video_source_resolver.dart` 的 `VideoSourceResolver`，只做 URL 识别与解析，不做 UI / 持久化 / 设置读取。
- 凭证统一由 `core/services/cookie_store.dart` 解析并生成 `Cookie` 请求头；解析器只接收可选的 `CookieStore` 并在请求头注入。
- 设置模型 `AppSettings` 只做数据与 JSON 序列化；状态变更集中在 `SettingsNotifier`；UI 不直接写 SharedPreferences。
- 禁止在 UI 内直接发 HTTP 或写站内解析逻辑。

## 2. 命名与文件组织

- 文件名 snake_case，类名 UpperCamelCase；解析器以 `_resolver.dart` 结尾，设置区块以 `_section.dart` 结尾。
- 每个文件一个主类（测试文件除外）；组件私有辅助类可与主组件同文件，超限时必须拆。
- 规模上限：新增 `.dart` 源文件 ≤ 300 行；单个函数 ≤ 60 行；单个 `build` 方法 ≤ 120 行（既有超限函数在交付清单中标注，不顺手重构）。
- 修改已有文件时不得因本次改动显著膨胀：新增的独立 UI 区块必须拆成组件文件，不向已有大文件继续堆叠。
- 已有文件超限属历史遗留，不在无关改动中顺手重构；在交付清单中标注并给出后续建议。

## 3. 接口与契约

- 对外接口（`VideoSourceResolver`、`CookieStore` 公开方法、`WebVideoResolver.fromConfig` 等）新增参数必须可选且有默认值，保持向后兼容。
- 用户可读错误统一抛 `FormatException`（中文提示 + 下一步操作）；网络 / IO 失败在服务层转换，不让原始异常直接冒到 UI。
- 解析结果 `ResolvedMedia` 必须携带播放所需 `httpHeaders`（UA / Referer / Cookie）；凭证只读，不输出到日志或明文展示在 UI 列表中。
- 时间相关逻辑必须可注入 `now`，便于单测固定时间。

## 4. 复用与抽象

- 重复出现的逻辑（Cookie 注入、域匹配、设置摘要）抽取为公共方法；不做一次性抽象。
- 不引入新依赖；不新增与需求无关的配置项；不新增“以后可能用到”的接口。
- 文件选择统一用已有依赖 `file_picker`；持久化目录统一由 `CookieStore.storageDirectory()` 计算。

## 5. 可测试性

- 解析 / 匹配逻辑纯函数化（`parseNetscape`、`parsePasted`、`headerFor`、`buildPlayUrlUrl` 等），不依赖网络。
- 时钟、代理、凭证以参数注入，默认值保持生产行为。
- 每个新功能至少覆盖：正常路径、边界（过期 / 域不匹配 / Secure）、序列化往返；UI 至少一个冒烟 widget 测试。

## 6. 代码卫生

- 无死代码、无未使用 import、无注释掉的旧代码、无空的占位分支与哑变量。
- 注释只写“为什么 / 约束”，不复述代码；中文注释与项目一致。
- 每次改动保持最小必要 diff，不顺手重构无关区域。

## 7. 交付前检查

- 对照本规范输出符合性清单（符合 / 偏离 + 原因 + 处理）。
- 列出臃肿信号（超大文件 / 函数、重复代码、过度抽象、死代码、无用依赖）及处理记录。
- `flutter analyze` 无 issues；`flutter test` 全部通过；Windows Release 可构建。
