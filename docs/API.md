# QRFlux API 文档

> 纯 MoonBit 零三方依赖二维码无损文件传输库与 CLI。所有核心算法（QR 编码/解码、GF(256)、
> Reed-Solomon ECC、RLE/deflate 策略封装、LT 喷泉码、图片解析）自研；PNG 的 zlib 解压复用
> MoonBit 标准库 `moonbitlang/core/compress/zlib`。

## 导入方式

```moonbit
import "vicTop-cw/QRFlux/src/qr" as qr
// 调用：@qr.encode_binary(...)
```

---

## 1. QR 编码核心（`src/qr/qrcode.mbt` / `tables.mbt` / `segment.mbt` / `bits.mbt` / `gf256.mbt`）

### 主要函数

- `encode_binary(data : FixedArray[Int32], level : EccLevel, version : Int32) -> QrCode`
  - 编码二进制字节（0..255）为单张 QR；`version=0` 自动选择版本，支持 V1~V40。
- `encode_segments(segments : Array[Segment], level : EccLevel, version : Int32) -> QrCode`
  - 多段编码（Numeric / Alphanumeric / Byte 模式混合）。
- `encode_static(data : FixedArray[Int32], level : EccLevel, version : Int32) -> StaticEncodeResult?`
  - 静态管线：自动选压缩策略（NoCompress / RLE / deflate）→ 打包头部 → 生成 QR。
- `ecc_low() / ecc_medium() / ecc_quartile() / ecc_high()` 创建纠错级别；
  `EccLevel::from_string(String) -> EccLevel`。
- `num_data_codewords(ver, level)`、`num_raw_data_modules(ver)`、
  `alignment_pattern_positions(ver)`、`char_count_bits(mode, version)`、
  `total_bits(segments, version)`、`format_bits(level)` 等底表/工具函数。
- `QrCode` 字段/方法：`version()`、`size()`、`level()`、`mask()`、`get_module(x, y) -> Bool`；
  `modules : FixedArray[FixedArray[Bool]]`。
- `BitBuffer`：`new()`、`append_bits(v, n)`、`append_bytes(bytes)`、`bit_at(i)`、`length()`、`to_bytes()`。
- `Segment::make_bytes(data)` 及 `mode()/num_chars()/data()`；`Mode = Numeric | Alphanumeric | Byte`。
- `StaticEncodeResult`：`qr()/algo_id()/original_size()/packaged_size()/compressed()/packaged_bytes()`。

### 压缩与打包（`strategy.mbt` / `package.mbt`）

- `compress(data, CompressionLevel)` / `decompress(data, level)`；
  `CompressionLevel = NoCompress | Fast | Best`。
- `compress_with_strategy(data, CompressionStrategy)` / `decompress_with_strategy`；
  `auto_compress(data)`、`select_strategy(data)`、`is_compression_beneficial(result)`、
  `compression_ratio(...)`、`get_savings(result)`、`get_savings_percent(result)`；
  `CompressionStrategy = NoCompress | FastRLE | BestSpeed | Balanced`。
- `rle_compress` / `rle_compress_optimized` / `rle_decompress` / `rle_decompress_optimized`。
- `package_with_header(data, compression_algo, compressed)` /
  `unpackage_from_header(pkg)`；
  `PackageHeader::make/from_bytes/to_bytes/is_compressed/compression_algo`；
  `crc16(data)`、`crc32(data)`。

---

## 2. QR 解码核心（`src/qr/decoder.mbt`）

- `decode_qr(matrix : FixedArray[FixedArray[Int32]]) -> FixedArray[Int32]?`
  - 从 0/1 模块矩阵解码（V1~V40、L/M/Q/H、Numeric/Alphanumeric/Byte）。
- `decode_from_qrcode(qr : QrCode) -> FixedArray[Int32]?`：直接从编码结果对象解码。
- 内部包含 BCH 格式信息/版本信息纠错、mask 反演、去交错、Berlekamp-Massey + Chien +
  Forney RS 纠错、段解码。纯函数、无外部依赖。

---

## 3. 图像入口解码（`src/qr/image_decode.mbt` / `adaptive_decode.mbt` / `png_decode.mbt` / `bmp_decode.mbt`）

### 像素矩阵入口

- `binarize_bitmap(gray : FixedArray[FixedArray[Int32]]) -> FixedArray[FixedArray[Bool]]?`
  - 全局 Otsu 二值化；`gray` 值域 0..255（越界值会钳制）；空图/锯齿行/单色图返回 None。
- `adaptive_binarize_bitmap(gray, tile : Int32) -> FixedArray[FixedArray[Bool]]?`
  - 分块 Otsu（`tile >= 8`）；平坦块回退全局阈值；空图/锯齿/tile<8/全平坦返回 None。
- `decode_from_pixels(gray) -> FixedArray[Int32]?`
  - 两级二值化（全局 Otsu → 自适应 Otsu）；每级先正常极性、失败再反色极性（深底浅码）重试；
    finder 1:1:3:1:1 定位 → 仿射重采样（V2+ 透视校正 fallback：alignment pattern + homography）
    → `decode_qr` 四向旋转重试。
  - 已知边界：V1 无 alignment pattern 仅仿射；强透视需 V2+；极端低对比度/重度模糊可能失败。

### 图片文件入口

- `decode_image_gray(data : Bytes) -> FixedArray[FixedArray[Int32]]?`
  - 按魔数嗅探 PNG 与 BMP，返回灰度像素矩阵（0..255）。
- `decode_png_gray(png : BytesView) -> FixedArray[FixedArray[Int32]]?`
  - PNG：非隔行与 **Adam7 隔行**；color type 0（灰度 1/2/4/8/16-bit）、2（RGB 8/16-bit）、
    3（调色板 PLTE，1/2/4/8-bit）、4（灰度+Alpha 8/16-bit）、6（RGBA 8/16-bit）；
    16-bit 取高字节转 8-bit；解析所有 chunk 并校验 **CRC-32**；自研反 filter（None/Sub/Up/Average/Paeth）。
  - 不支持：APNG 动画、ICC/gamma 色彩管理、alpha 混合（忽略 alpha）。
- `decode_bmp_gray(bmp : BytesView) -> FixedArray[FixedArray[Int32]]?`
  - BI_RGB：1/4/8 bpp 调色板、16 bpp（默认 5-5-5）、24 bpp BGR、32 bpp BGRA/BGRX；
    BI_BITFIELDS：16/32 bpp 掩码；BI_RLE8/BI_RLE4（EOL/EOB/delta/absolute，截断防护）；
    bottom-up 与 top-down（负高度）。
  - 不支持：OS/2 核心头（header<40）、BI_JPEG/BI_PNG、PNG-inside-BMP；alpha 忽略。
- `bytes_of_i32(data : FixedArray[Int32]) -> Bytes`：辅助把 0..255 数组转 Bytes。

### 图片生成（`src/qr/image.mbt` / `color_qr.mbt`）

- `to_pbm(qr, scale, quiet_zone) -> String`、`to_svg(qr, scale, quiet_zone) -> String`、
  `to_png(qr, scale, quiet_zone) -> FixedArray[Int32]`（PNG bit_depth=1，stored block，可随 `--output` 落盘）。
- 彩色 QR（非标准 4 色 2bits/module，需专用解码器）：
  `ColorQREncoder::new(version)`、`encode(data)`、`decode(matrix)`；
  `ColorQRColor::from_bits/to_bits/from_rgb/to_rgb`、`color_red/green/blue/white()`、
  `decode_color_from_rgb(rgb, size)`、`color_qr_to_svg` / `color_qr_to_ppm`。

---

## 4. 动态码流协议（`src/qr/stream.mbt` / `fountain.mbt`）

- `split_into_frames(data, max_payload) -> Array[FixedArray[Int32]]`
  - 每帧带 16 字节帧头（magic/version/total_frames/current_frame/data_length/checksum）；
    `max_payload <= 0` 或总帧数 > 65535 返回空数组。
- `reassemble_frames(frames) -> FixedArray[Int32]?`
  - 支持任意帧顺序（按 current_frame 排序）、检查帧数/data_length 上限/校验和；
    缺帧/重复帧/校验失败返回 None。
- `FrameHeader::make/from_bytes/to_bytes`。
- LT 喷泉码：`LTFountain::new(block_size, num_blocks)`、`split(data)`、`encode_block`、
  `encode_all(data, count)`、`decode(blocks)`、`robust_soliton_degree`、`select_blocks`、
  `calculate_frames_needed`。
  - 注：动态码流当前不自动压缩（压缩封装属于静态管线 `encode_static`）；可在调用方先
    `auto_compress`。

---

## 5. CLI（`cmd/main/main.mbt`）

```text
# 批量交叉验证（默认模式；输出 CASE / STATIC_CASE 供 scripts/verify_*.py）
moon run cmd/main > batch.txt

# 编码单张 QR（文本）
moon run cmd/main -- --text "Hello" --ecl M --format pbm

# 编码任意二进制文件（binary-safe；与 --text 互斥）
moon run cmd/main -- --file input.bin --ecl M --format png --output qr.png

# 静态管线（压缩+打包；可直接输出 hex）
moon run cmd/main -- --file input.bin --encode-static --ecl M --format hex

# 动态码流（分片多帧；--output <dir> 可落盘每帧图片）
moon run cmd/main -- --file input.bin --encode-dynamic --frame-size 500 --output frames/

# 解码静态/动态（hex）
moon run cmd/main -- --decode-static --hex <hex>
moon run cmd/main -- --decode-dynamic --hex <hex1;hex2;...>

# 图片解码（PNG / BMP）
moon run cmd/main -- --decode-image-b64 <base64_png>
moon run cmd/main -- --decode-image-file shot.png
moon run cmd/main -- --decode-image-dir frames_dir/   # 目录内 PNG/BMP 按名排序→逐帧解码→重组
```

参数：
- `--text <string>`：UTF-8 文本（与 `--file` 二选一）。
- `--file <path>`：读取原始字节编码（二进制安全；缺失/空文件报错）。
- `--ecl <L|M|Q|H>`：纠错级别（默认 M）。
- `--format <pbm|svg|png|hex>`：输出格式（默认 pbm；`--encode-static/--encode-dynamic` 支持 hex）。
- `--output <file|dir>`：单图文件路径或动态多帧输出目录（目录会递归创建）。
- `--encode-static` / `--encode-dynamic` / `--frame-size <n>`。
- `--decode-static --hex <hex>` / `--decode-dynamic --hex <hex1;hex2;...>`。
- `--decode-image-b64 <base64>`：小图快捷入口（受命令行长度限制 ≈28KB）。
- `--decode-image-file <path>`：直接读磁盘 PNG/BMP（无命令行长度上限；支持大图）。
- `--decode-image-dir <dir>`：读取目录里 `.png`/`.bmp` 文件（按文件名排序、忽略其它文件），
  逐帧解码并 `reassemble_frames`，输出 `REASSEMBLED_HEX`。
- `--help` / `-h`。

---

## 6. Web / WASM 接口

### `web/server.js` HTTP API（PORT=3000, localhost）

- `POST /api/encode-static` `{text, ecl}` → `{success, hex, output}`
- `POST /api/decode-static` `{hex}` → `{success, output}`
- `POST /api/encode-dynamic` `{text, frame_size, ecl}` → `{success, hex, output}`
- `POST /api/decode-dynamic` `{hex}` → `{success, output}`
- `POST /api/decode-image` `{image: dataURL/base64}` → `{success, decoded, output}`
  - 实现：服务端把图片 base64 写入临时文件 → CLI `--decode-image-file` → 清理临时文件；
    不再有 30KB base64 上限。
- 静态页面：`/` → `index.html`；`/camera`（`/camera.html`）→ `camera.html`；
  `/wasmapi.js` 提供 `moon build --target js` 生成的浏览器内引擎（缺失时页面降级）。
- `camera.html`：主路径为浏览器内 js 引擎（`/wasmapi.js`）与本地 `/api/decode-image`；
  最后回退到 CDN 加载的 jsQR（离线且无构建产物时不可用）。

### 导出函数（`src/wasmapi` / `src/web`）

- `src/wasmapi`（foreign_library）：`qrflux_encode_qr(text, version, ecl)`、
  `qrflux_decode_qr(hex)`、`qrflux_decode_image_png(b64)`（js 后端产物可用；wasm-gc 受
  non-null externref/字符串 ABI 限制未启用）。
- `src/web`：`web_encode_qr/web_decode_qr/web_encode_static/web_encode_dynamic/
  web_decode_image/web_get_capacity/wasm_*`。

---

## 7. 验证脚本（`scripts/`）

- `verify_qr.py`：矩阵 CASE 的 zxing-cpp 交叉验证（V1~V39，165/165）。
- `verify_static.py` / `verify_dynamic.py` / `verify_edge_cases.py`：静态/动态/边界交叉验证。
- `verify_image_pipeline.py`：PNG/BMP 原始字节 + PIL 辅助的 GIF/TIFF/JPEG/WebP 截图扰动 E2E。
- `verify_image_roundtrip.py`：静态管线 PBM 图片往返 + zxing-cpp + Python decode_static。
- `verify_png_files.py`：仓库 `qrflux_test*.png` 真实图片 zxing-cpp 交叉验证
  （14 OK；`qrflux_test_mutated/empty_image/large_bad` 为预期失败 fixture）。
- `analyze_interleave.py` / `compare_with_reference.py` / `repro_wasm_export_issue.cjs`：诊断/复现脚本。

## 8. 已知限制速览

- V40 大尺寸 QR 在部分第三方解码器（zxing-cpp）上解码不稳定；自研解码器可解。
- 核心直读仅 PNG/BMP；GIF/TIFF/JPEG/WebP 需外部转为像素。
- 彩色 QR 非标准，需专用解码器；受光照/白平衡影响。
- V1 无 alignment pattern 仅仿射；极端光照/重度模糊可能失败。
- 浏览器 wasm-gc 路线受限（走 js 后端产物）；jsQR 降级依赖 CDN。
- 动态码流不自动压缩；CLI base64 图片入口仍受命令行长度约束（用 `--decode-image-file`）。
