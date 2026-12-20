# 图片测试加强 汇报

**日期**：2026-12-20
**任务**：图片测试加强（image robustness hardening）
**执行人**：指挥官（worker 调度受模块根约束，直接执行并验证）

## 结果摘要
新增 19 个真实图片鲁棒性测试 + 1 个 zxing 交叉验证脚本，全量 1395 个测试通过。

## 变更清单
| 文件 | 变更 |
|---|---|
| `src/qr/image_robustness_extra_test.mbt`（新增） | 18 个黑盒测试 + PNG 字节构造 helper（`ire_` 前缀） |
| `cmd/main/file_output_wbtest.mbt` | 追加测试 30：退化 PNG 落盘往返 + finder 变异对照 |
| `scripts/verify_png_files.py`（新增） | zxing-cpp 独立解码仓库内全部 `qrflux_test*.png` |

### 新增覆盖场景（src/qr，18 个）
1. 非整数缩放 7.3 px/module + 平移 (2,3) — 可解码
2. 非整数缩放 6.4 px/module（V3）+ 平移 (1,2) — 可解码
3. 对角角落阴影 strength 0.72 — 两级二值化可解码
4. 轻 3x3 均值模糊 — 可解码
5. **变异对照**：模糊图上涂白左上 finder — 必须 None
6. quiet zone 1 — 可解码
7. quiet zone 0 行为锁 — 当前可解码（已锁定）
8. 反色（深底浅码）行为锁 — 当前返回 None（已锁定）
9-13. PNG 颜色类型真实字节：gray8、gray1、RGB(2 带色偏)、RGBA(6)、gray+alpha(4) — 均解码还原
14-15. PNG palette(3)、interlaced — 必须 None
16-17. PNG tEXt 辅助 chunk、双 IDAT 拆分 — 可解码
18. **变异对照**：IDAT 载荷翻字节 — 不得返回原始 payload

### cmd/main 新增（1 个）
- 测试 30：PNG 落盘 → 读回 → `decode_image_gray` → 注入 ±40 确定性噪声 → `decode_from_pixels` 还原；
  变异对照：同一图涂白左上 finder 区域 → 必须 None。

## 资源消耗
- 计算：单包 src/qr 测试 2 次 + 全量 `moon test --target js` 1 次 + fmt/check
- 时间：约 3 分钟

## 验证证据
- `moon fmt` exit 0；`moon fmt --check` exit 0
- `moon check --target js` exit 0（2 个既有 unused_value 警告，位于 cmd/main/fs_js.mbt）
- `moon test --target js`：**Total tests: 1395, passed: 1395, failed: 0**
  - src/qr 包：1223（新增 18）
  - cmd/main 包：116（新增 1）

## 遗留风险
1. `scripts/verify_png_files.py` 未实跑：本会话进程白名单无 python；需人工执行
   `pip install zxing-cpp Pillow && python scripts/verify_png_files.py` 完成独立交叉验证。
2. 反色二维码当前不支持（锁定 None）；如需支持应另立任务在 `scan_line_hits` 增加反色分支。
3. PNG 解码器不校验 chunk CRC（既有行为，未改动）；本轮用 zlib/Adler 载荷损坏做变异对照。
4. worker 子代理无法在根模块 + 脏工作树上派发，本轮由指挥官直接执行。

## 后续建议
1. 人工跑 `python scripts/verify_png_files.py` 补齐 zxing 交叉验证记录。
2. 若产品需要反色/低对比度场景，考虑在 image_decode 增加反色重试（可作为新任务）。
3. 将 `qrflux_test_*` 落盘残留统一加入 `.gitignore` 或移到 `tests/output/`。

## 来源
- 指令：用户「继续加强图片测试」
- 产出物：`src/qr/image_robustness_extra_test.mbt`、`cmd/main/file_output_wbtest.mbt`、`scripts/verify_png_files.py`
