# 已知问题清零 汇报（fist-mbt 自主推进）

**日期**：2026-12-20
**任务**：fist-mbt namespace=qrflux：T0r2 / T0r3 / T0r4 / T0r5
**执行人**：openseek-qrflux（指挥官验收并归档）

## 结果摘要
用 fist-mbt 完成 4 个任务闭环（发布→认领→执行→外部判据→验收→归档），解决了上一轮列出的全部可执行已知问题：
PNG/BMP 格式支持补齐、CLI 大图输入限制、反色已支持、文档数字/限制同步。全量 1408/1408 测试通过。

## 任务分配记录
| 任务 | 内容 | 外部判据 run_check | 终态 |
|---|---|---|---|
| T0r2 | PNG palette/16-bit/Adam7/CRC 校验 | check:T0r2:r1 fmt --check passed；r2 moon test passed | 已归档 |
| T0r3 | CLI --decode-image-file 大图入口 | check:T0r3:r1（zxing 脚本；fixtures 预期集合修正后 T0r5 r1 重新通过） | 已归档 |
| T0r4 | BMP 16bpp/BI_BITFIELDS/4bpp/RLE8/RLE4 | check:T0r4:r1 fmt --check passed；r2 moon test passed | 已归档 |
| T0r5 | 文档同步 + 交叉验证脚本 fixture 修正 | check:T0r5:r1 zxing 脚本 passed（ok=14 fail=0 total=17） | 已归档 |

## 修复的已知问题
1. **PNG 边界**：palette(3, PLTE)、bit depth 16（gray/RGB/gray+alpha/RGBA 高字节转 8-bit）、
   Adam7 隔行（7 pass 解交错）、chunk CRC-32 校验（坏 CRC 拒收）。
2. **BMP 边界**：16bpp BI_RGB 默认 5-5-5、BI_BITFIELDS（16/32bpp 掩码）、4bpp BI_RGB、
   BI_RLE8/BI_RLE4（含 EOL/EOB/delta/absolute 与截断防护）。
3. **CLI 大图输入**：新增 `--decode-image-file <path>`，直接读磁盘 PNG/BMP，绕过 base64 ≈28KB 命令行上限；
   与 `--decode-image-b64` 共用解码/打印核心。
4. **文档漂移**：README/申报书/USAGE/API/FIST-TASK-TREE 测试数统一为 1408；PNG/BMP 支持范围、
   CLI 文件输入、camera.html 主路径说明、plans/image-file-output.md 状态（已实现）同步。
5. **测试夹具**：`scripts/verify_png_files.py` 预期失败集合补 `qrflux_test_empty_image.png`、
   `qrflux_test_large_bad.png`（均为测试故意生成的坏文件），交叉验证恢复 0 失败。

## 验证证据
- `moon fmt --check` exit 0
- `moon check --target js` exit 0
- `moon test --target js`：**Total tests: 1408, passed: 1408, failed: 0**
  - 新增测试（相对 1398）：PNG palette / 16-bit gray,RBG,RGBA / interlaced gray,RGBA / 坏 CRC 变异对照 /
    BMP 16bpp 555 / 16bpp 565 / RLE8 / RLE4 / 截断 RLE / CLI 大图文件解码
- `py -3.13 scripts/verify_png_files.py`：ok=14 fail=0 total=17

## 遗留风险
1. 客观边界仍存在并已在文档如实标注：V40 第三方 zxing-cpp 限制；wasm-gc 浏览器路线受阻；彩色 QR 非标准需专用解码器；V1 无 alignment pattern 仅仿射；极端光照/重度模糊仍可能失败。
2. T0r3 的 run_check r1 曾因测试生成的两个坏 PNG fixture 未列入交叉验证脚本预期失败集合而 failed；已通过修脚本在 T0r5 复验通过（ok=14 fail=0）。
3. 仓库根目录历史测试产物仍在磁盘（已 .gitignore，未删除）；`file.txt` 未跟踪。
4. 未 git commit / push（本轮结束前将按用户既有授权提交，见最终答复）。

## 后续建议
1. 把 RLE8/RLE4 的 absolute/delta 路径也补上专门测试（当前已有基础 RLE 用例与截断对照）。
2. 清理根目录历史测试产物（需用户确认删除）。
3. 视需要为 `--decode-image-file` 增加 web API 直传文件路径（当前 web 用 base64 JSON，已在本地上限内）。

## 超额内容
- 额外补全了 BMP 的 BI_BITFIELDS 32bpp 掩码路径与 4bpp BI_RGB。
- 交叉验证脚本纳入 fist-mbt run_check 作为外部判据，任务验收可复核。

## 来源
- 用户指令：「/goal 使用fist-mbt 解决本项目已知的问题」
- 技能：`E:/IDEProjects/AI/Actus/.openseek/memory/skills/actus/SKILL.md`
- 任务：fist-mbt T0r2/T0r3/T0r4/T0r5（namespace=qrflux）
