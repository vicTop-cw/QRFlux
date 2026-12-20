# 计划：QRFlux 图片落盘

> **状态**：已实现（2026-12-20：--output 单图/动态多帧落盘、路径遍历防护、--decode-image-file）
> **优先级**：高 — 核心用途阻塞项
> **创建**：2026-12-10

## 一、问题陈述

QRFlux 的核心定位是**异机器无网数据传输**（跳板机、内网、涉密场所、设备间直连）。完整传输链路为：

```
远端机器：数据 → 压缩 → 分片 → QR 码 → 生成图片文件 → 屏幕/传输
本地机器：截图/接收图片 → 像素解码 → QR 解码 → 重组 → 无损还原
```

当前 CLI 已有 `--output <file>` 参数，但**未实现，始终写 stdout**。这意味着：

1. 远端机器上无法直接生成 QR 图片文件——必须手动从 stdout 捕获 base64 再转写文件
2. 动态码流多帧场景下，每帧需单独运行一次 CLI 并手动保存，无法批量落盘
3. 跳板机场景下用户无法一键生成可扫描的图片文件

**这是核心用途的直接阻塞项。**

## 二、目标

### P0：单帧图片落盘

- `--output <file>` 参数生效，将 QR 图片直接写入指定文件路径
- 支持 PNG / PBM / SVG 三种格式
- 不指定 `--output` 时保持现有行为（写 stdout），向后兼容

### P1：动态码流批量落盘

- `--encode-dynamic --output <dir>` 时，每帧 QR 自动写入 `<dir>/frame_001.png`、`<dir>/frame_002.png`、...
- 同时生成 `<dir>/manifest.json`（帧数、frame-size、原始数据 hash），供接收端校验

### P2：落盘往返测试

- 落盘后重新读取文件 → 解码 → 验证原始数据无损
- PNG 落盘 → 文件读取 → `decode_png_gray` → `decode_from_pixels` → 原始数据
- PBM/SVG 落盘 → 文件读取 → 像素解析 → `decode_from_pixels` → 原始数据

## 三、实现方案

### 3.1 MoonBit 文件写入 API

MoonBit 标准库提供 `@fs.write_file(path, content)` 和 `@fs.write_file_bytes(path, bytes)`（需确认 JS/native 后端可用性）。若 `@fs` 不可用，走以下路径：

- **JS 后端**：通过 FFI 调用 Node.js `fs.writeFileSync(path, buffer)`
- **Native 后端**：通过 FFI 调用 C `fopen/fwrite/fclose`

### 3.2 CLI 改动（`cmd/main/main.mbt`）

```
当前流程：
  parse args → encode → format → print to stdout

改为：
  parse args → encode → format →
    if --output <file>:
      PNG: write bytes to file
      PBM/SVG: write string to file
    else:
      print to stdout (现有行为)
```

### 3.3 动态码流批量落盘

```
--encode-dynamic --output <dir>:
  for each frame:
    qr = encode_frame(data, frame_idx)
    png = to_png(qr, scale, quiet_zone)
    write <dir>/frame_{idx:03d}.png
  write <dir>/manifest.json
```

### 3.4 `--output` 参数语义

| 调用形态 | 行为 |
|---|---|
| `--output out.png` | 单帧：写入指定文件 |
| `--output out.pbm` | 单帧：写入指定文件 |
| `--output out.svg` | 单帧：写入指定文件 |
| `--output frames/` + `--encode-dynamic` | 多帧：每帧写入 `<dir>/frame_NNN.png` + manifest.json |
| 无 `--output` | 保持现有 stdout 行为 |

格式推断：优先看 `--format`，其次看 `--output` 的扩展名（.png/.pbm/.svg）。

## 四、验收标准

1. `moon run cmd/main -- --text "Hello" --format png --output hello.png` → `hello.png` 文件存在且可被图片查看器打开
2. `moon run cmd/main -- --text "Hello" --format pbm --output hello.pbm` → `hello.pbm` 文件存在且格式合规
3. `moon run cmd/main -- --text "Hello" --format svg --output hello.svg` → `hello.svg` 文件存在且可在浏览器渲染
4. `moon run cmd/main -- --text "Long..." --encode-dynamic --frame-size 50 --output frames/` → `frames/` 下生成 `frame_001.png` ... `frame_NNN.png` + `manifest.json`
5. 落盘 PNG → 重新读取 → `--decode-image-b64` → 原始数据无损还原
6. 不指定 `--output` 时行为与现有版本完全一致（零回归）
7. `moon test --target js` 全量绿（现有 1332+ 测试零回归）

## 五、已知约束

- Windows 命令行长度限制 ~8KB，大图 base64 传参受限——落盘后此问题自然消解
- MoonBit `@fs` 模块在 JS/native 后端的 API 差异需实测确认
- 动态码流帧数可能很大（1KB 数据 / 50B 每帧 = 20 帧），批量落盘需考虑目录创建和文件名溢出

## 六、实现顺序

1. 确认 MoonBit 文件写入 API（`@fs` 或 FFI 路径）
2. 实现 P0：单帧 `--output <file>` 落盘（PNG/PBM/SVG 三格式）
3. 加测试：落盘 → 读回 → 解码 → 验证往返
4. 实现 P1：动态码流批量落盘 + manifest.json
5. 加测试：批量落盘 → 逐帧读回 → 解码重组 → 验证往返
6. 更新 README 使用示例
