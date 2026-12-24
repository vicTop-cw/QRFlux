# Changelog

## Unreleased (2026-12-20)

### Added
- PNG 解码补全：调色板 PLTE（1/2/4/8-bit）、16-bit（灰度/RGB/灰度+Alpha/RGBA）、Adam7 隔行解码、chunk CRC-32 校验
- BMP 解码补全：BI_RGB 1/4/8/16/24/32bpp（16bpp 默认 5-5-5）、BI_BITFIELDS 16/32bpp 掩码、BI_RLE8/BI_RLE4（EOL/EOB/delta/absolute，截断防护）
- CLI `--decode-image-file <path>`：直接读磁盘 PNG/BMP，绕过 base64 ≈28KB 命令行长度限制
- CLI `--file <path>`：二进制安全文件输入编码（与 `--text` 互斥）
- CLI `--decode-image-dir <dir>`：动态多帧目录批量解码（排序 PNG/BMP → 逐帧解码 → reassemble）
- Web `/api/decode-image`：改为服务端临时文件 + `--decode-image-file`（移除 30KB base64 上限，用后清理）；删除遗留 `web/demo.html`
- 覆盖率收口：decoder 畸形 bitstream 白盒 + BMP 调色板回退/RLE top-down 点覆盖；src/qr 2128/2147（99.1%），测试数 1460
- 图片反色极性重试：深底浅码截图可解（正常极性失败后二值化取反重试）
- 图片鲁棒性测试：非整数缩放/偏移、角落阴影、模糊、紧静区、PNG 颜色类型与过滤器 1-4、坏 CRC/截断变异对照、真实落盘与退化往返
- `scripts/verify_png_files.py`：zxing-cpp 独立交叉验证仓库真实 PNG（14/14 OK + 变异 fixture 预期失败）
- 图像入口边界测试：空/锯齿位图、像素越界钳制、单色退化、自适应分块平块回退
- 覆盖率收口补强：whitebox 测试驱动几何退化分支 + 黑盒错误分支（stream/package/strategy/color_qr/PNG/BMP）；src/qr 行覆盖 2065→2107/2147 (98.1%)，测试数 1426→1445
- 文档同步：测试数 1460、能力表/已知限制/API.md 补全（CLI 全参数、图像管线、Web API、导出面）

### Fixed
- 文档测试数与格式/CLI 限制描述漂移（README/申报书/USAGE/API/FIST-TASK-TREE/camera/plans）

### Known limitations
- V40 大尺寸 QR 在部分第三方解码器上存在解码限制（自研解码器可正常还原）
- 浏览器 wasm-gc 路线受工具链限制；当前浏览器内引擎走 js 后端产物
- 彩色 QR 非标准方案，需专用解码器；V1 无 alignment pattern 仅仿射；极端光照/重度模糊仍可能失败

## 0.2.0 (2026-11-15)

### Added
- 图像入口解码：Otsu 二值化 + finder 定位 + 仿射重采样 + 四向旋转重试（`decode_from_pixels`）
- 透视校正：alignment pattern 锚定四点 homography（V2+），仿射失败自动回退
- PNG 文件直读：自研 chunk 解析 + 反 filter（5 种）+ 位深/色彩展开（灰度 1/2/4/8bit、RGB、灰度+Alpha、RGBA）
- BMP 文件直读：24/32bpp BGR(A) + 8/1bit 调色板，bottom-up/top-down
- 统一图像入口 `decode_image_gray`：PNG/BMP 魔数自动分流，web 与 CLI 共用
- 自适应阈值：tile×tile 分块 Otsu（全局失败后自适应重试），亮度不均/侧光场景可解；渐变光照 25%-100% E2E 用例
- CLI `--decode-image-b64`：格式自动探测的截图解码（含命令行长度预算检查）
- 多格式截图 E2E（`scripts/verify_image_pipeline.py`）：PNG/BMP raw/GIF/TIFF/JPEG q70-95/WebP + 渐变光照 + 多帧序列，21/21
- **动态码流忠实图像 E2E**：`--encode-dynamic --format png`（每帧输出 PNG + FRAME_HEX）→ 截图扰动 → `--decode-image-b64`（IMAGE_HEX）→ `--decode-dynamic --hex`（REASSEMBLED_HEX）→ 原始 payload，接缝闭环
- **浏览器内引擎启用**：MoonBit js 产物（`/wasmapi.js`）作为 camera.html 主解码路径，server API 与 jsQR 降级
- WASM/JS 导出面（`src/wasmapi`，foreign_library + `#export_name`）：js 产物 ESM 接线；wasm-gc 符号亦验证（host 侧 non-null externref 仍受 JS API 限制）
- 复现脚本 `scripts/repro_wasm_export_issue.cjs`（修复后 not reproduced，留作回归）

### Fixed
- **hex 格式化 bug（js 后端）**：`String[i]` 在 js 后端返回 UTF-16 码点 Int，`digits[i].to_string()` 输出数字字符串（"f" → "102"），导致引擎 payload 静默错乱（表现即 moon#2527）；改用整数 `match` 字面量修复。由 MoonBit 官方在 moon#2527 源级诊断确认
- BMP bottom-up 行分配时序错误：循环内按 row 索引重新分配覆盖了转置行 y 的写入数据（top-down 侥幸正确）
- `web/server.js` 命令行长度上限：`execSync` 经 cmd.exe 有 ~8191 字符上限，长 base64 必然失败；改 `spawnSync` argv 数组直走 CreateProcess

### Changed
- moon fmt 语法迁移：`} derive(...)` → 前置 `#derive(...)`（moon 0.1.20261104 起 deprecated_syntax）
- README/申报书读数与实测对齐（测试 1287 → 1332、WASM 尺寸按当前构建、V40 H 容量 1273）

### Known limitations
- V40 大尺寸 QR 在部分第三方解码器上存在解码限制（自研解码器可正常还原）
- 浏览器内引擎未启用（issue #2527）；前端走本地 Node 服务转发
- CLI 图片传参受命令行长度限制（base64 ≈30KB），超大截图需先裁剪/缩放
- 无局部自适应阈值（亮度不均场景需调用方预处理）；V1 无 alignment pattern，仅仿射

## 0.1.0 (2026-11-02)

- 初始版本：QR 编码器（V1~V40 全版本，L/M/Q/H 四档纠错）、自研解码器（矩阵入口）、静态/动态码流管线（LT 喷泉码）、彩色 QR（4 色 2bits/module）、WASM 绑定、前端演示、交叉验证（zxing-cpp）
