///|
/// 真实图片落盘往返测试
///
/// 测试链路：生成 QR → 落盘 PNG 文件 → 读取文件 → decode_image_gray → decode_from_pixels → 验证原始数据
///
/// 这不是内存中的编码/解码测试——图片真正写入磁盘文件，再从磁盘文件读取回来解码。
/// 这验证了 QRFlux 的核心用途：异机器无网数据传输（跳板机场景）。

///|
/// 测试 1：PNG 落盘 → 读取 → decode_image_gray → decode_from_pixels → 验证原始数据
test "file_output: png roundtrip" {
  let data = gen_random(20)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_data = @qr.to_png(qr, 10, 4)
  let png_bytes = png_to_bytes(png_data)
  let path = "qrflux_test_roundtrip.png"
  let code = write_file_impl(path, png_bytes)
  assert_true(code == 0)
  let read_back = read_file_impl(path)
  assert_true(read_back.length() > 0)
  let gray = match @qr.decode_image_gray(read_back) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  match @qr.decode_from_pixels(gray) {
    Some(decoded) => {
      assert_true(decoded.length() == data.length())
      for i = 0; i < data.length(); i = i + 1 {
        assert_true(decoded[i] == data[i])
      }
    }
    None => assert_true(false)
  }
}

///|
/// 解析 PBM P1 格式文本为灰度像素二维数组。
/// PBM 1（黑色）→ 灰度 0，PBM 0（白色）→ 灰度 255。
fn parse_pbm_to_gray(pbm : String) -> FixedArray[FixedArray[Int32]]? {
  let lines = pbm.split("\n").to_array()
  if lines.length() < 3 {
    return None
  }
  if lines[0] != "P1" {
    return None
  }
  let dims = lines[1].split(" ").to_array()
  if dims.length() < 2 {
    return None
  }
  let width = match parse_int(dims[0].to_owned()) {
    Some(w) => w
    None => return None
  }
  let height = match parse_int(dims[1].to_owned()) {
    Some(h) => h
    None => return None
  }
  if width <= 0 || height <= 0 {
    return None
  }
  let result = FixedArray::make(height, FixedArray::make(0, 0))
  let mut row_idx = 0
  for i = 2; i < lines.length(); i = i + 1 {
    if row_idx >= height {
      break
    }
    let line = lines[i].to_owned()
    if line == "" {
      continue
    }
    let pixels = line.split(" ").to_array()
    let row = FixedArray::make(width, 0)
    let mut col = 0
    for j = 0; j < pixels.length(); j = j + 1 {
      if col >= width {
        break
      }
      if pixels[j] == "1" {
        row[col] = 0
      } else {
        row[col] = 255
      }
      col = col + 1
    }
    result[row_idx] = row
    row_idx = row_idx + 1
  }
  if row_idx != height {
    return None
  }
  Some(result)
}

///|
/// 测试 2：PBM 落盘 → 读取 → 解析 PBM → 验证像素值与 QR 模块匹配
/// 注：decode_from_pixels 面向高分辨率截图（scale>=5），PBM scale=1
/// 的 3x3 邻域投票会跨模块边界，故不经过 decode_from_pixels。
/// 此测试验证 PBM 文件往返完整性：写入 → 读取 → 解析 → 像素值校验。
test "file_output: pbm roundtrip" {
  let data = gen_text(15)
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let pbm_content = @qr.to_pbm(qr, 4)
  let path = "qrflux_test_pbm.pbm"
  let code = write_file_impl(path, @utf8.encode(pbm_content))
  assert_true(code == 0)
  let read_bytes = read_file_impl(path)
  assert_true(read_bytes.length() > 0)
  let read_str = @utf8.decode(read_bytes)
  assert_true(read_str == pbm_content)
  let gray = match parse_pbm_to_gray(read_str) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  let qr_size = qr.size()
  let quiet = 4
  let total = qr_size + quiet * 2
  assert_true(gray.length() == total)
  assert_true(gray[0].length() == total)
  for y = 0; y < total; y = y + 1 {
    for x = 0; x < total; x = x + 1 {
      let in_qr = x >= quiet &&
        x < quiet + qr_size &&
        y >= quiet &&
        y < quiet + qr_size
      if in_qr {
        let dark = qr.get_module(x - quiet, y - quiet)
        let expected = if dark { 0 } else { 255 }
        assert_true(gray[y][x] == expected)
      } else {
        assert_true(gray[y][x] == 255)
      }
    }
  }
}

///|
/// 测试 3：SVG 落盘 → 读取 → 验证 SVG 内容结构
test "file_output: svg write" {
  let data = gen_random(10)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let svg_content = @qr.to_svg(qr, 10, 4)
  let path = "qrflux_test_svg.svg"
  let code = write_file_impl(path, @utf8.encode(svg_content))
  assert_true(code == 0)
  let read_back = read_file_impl(path)
  assert_true(read_back.length() > 0)
  let read_str = @utf8.decode(read_back)
  assert_true(read_str == svg_content)
  let svg_prefix = read_str[:5].to_owned()
  assert_true(svg_prefix == "<svg ")
}

///|
/// 测试 4：不同版本 QR 的 PNG 落盘往返（V1~V5）
test "file_output: png roundtrip multiple versions" {
  let test_cases : Array[(Int32, String)] = [
    (5, "L"),
    (10, "M"),
    (20, "Q"),
    (50, "L"),
    (100, "M"),
  ]
  for case in test_cases {
    let (len, ecl) = case
    let data = gen_random(len)
    let level = ecl_from_name(ecl)
    let qr = @qr.encode_binary(data, level, 1)
    let png_data = @qr.to_png(qr, 10, 4)
    let png_bytes = png_to_bytes(png_data)
    let path = "qrflux_test_v" + len.to_string() + ".png"
    let code = write_file_impl(path, png_bytes)
    assert_true(code == 0)
    let read_back = read_file_impl(path)
    assert_true(read_back.length() > 0)
    let gray = match @qr.decode_image_gray(read_back) {
      Some(g) => g
      None => {
        assert_true(false)
        continue
      }
    }
    match @qr.decode_from_pixels(gray) {
      Some(decoded) => {
        assert_true(decoded.length() == data.length())
        for i = 0; i < data.length(); i = i + 1 {
          assert_true(decoded[i] == data[i])
        }
      }
      None => assert_true(false)
    }
  }
}

///|
/// 测试 5：静态管线 PNG 落盘往返
test "file_output: static pipeline png roundtrip" {
  let data = gen_text(50)
  let result = @qr.encode_static(data, @qr.ecc_medium(), 1)
  match result {
    None => assert_true(false)
    Some(r) => {
      let qr = r.qr()
      let png_data = @qr.to_png(qr, 10, 4)
      let png_bytes = png_to_bytes(png_data)
      let path = "qrflux_test_static.png"
      let code = write_file_impl(path, png_bytes)
      assert_true(code == 0)
      let read_back = read_file_impl(path)
      assert_true(read_back.length() > 0)
      let gray = match @qr.decode_image_gray(read_back) {
        Some(g) => g
        None => {
          assert_true(false)
          return
        }
      }
      match @qr.decode_from_pixels(gray) {
        Some(decoded) => {
          let unpacked = match @qr.decode_static(decoded) {
            Some(d) => d
            None => {
              assert_true(false)
              return
            }
          }
          assert_true(unpacked.length() == data.length())
          for i = 0; i < data.length(); i = i + 1 {
            assert_true(unpacked[i] == data[i])
          }
        }
        None => assert_true(false)
      }
    }
  }
}

///|
/// 测试 6：动态码流批量落盘 → 读取每帧 PNG → 解码 → reassemble_frames → 验证原始数据
test "file_output: dynamic stream batch write" {
  let data = gen_random(100)
  let frames = @qr.split_into_frames(data, 50)
  let total = frames.length()
  assert_true(total > 0)
  let dir = "qrflux_test_dynamic"
  let _ = mkdir_impl(dir)
  let decoded_frames : Array[FixedArray[Int32]] = []
  for i = 0; i < total; i = i + 1 {
    let qr = @qr.encode_binary(frames[i], @qr.ecc_medium(), 1)
    let png_data = @qr.to_png(qr, 10, 4)
    let png_bytes = png_to_bytes(png_data)
    let fname = dir + "/frame_" + frame_num_str(i) + ".png"
    let code = write_file_impl(fname, png_bytes)
    assert_true(code == 0)
    let read_back = read_file_impl(fname)
    assert_true(read_back.length() > 0)
    let gray = match @qr.decode_image_gray(read_back) {
      Some(g) => g
      None => {
        assert_true(false)
        continue
      }
    }
    match @qr.decode_from_pixels(gray) {
      Some(decoded) => {
        assert_true(decoded.length() == frames[i].length())
        for j = 0; j < frames[i].length(); j = j + 1 {
          assert_true(decoded[j] == frames[i][j])
        }
        decoded_frames.push(decoded)
      }
      None => assert_true(false)
    }
  }
  match @qr.reassemble_frames(decoded_frames) {
    Some(reassembled) => {
      assert_true(reassembled.length() == data.length())
      for i = 0; i < data.length(); i = i + 1 {
        assert_true(reassembled[i] == data[i])
      }
    }
    None => assert_true(false)
  }
  let manifest = "{\"total_frames\":" +
    total.to_string() +
    ",\"frame_size\":50}"
  let mcode = write_file_impl(dir + "/manifest.json", @utf8.encode(manifest))
  assert_true(mcode == 0)
  let mread = read_file_impl(dir + "/manifest.json")
  assert_true(mread.length() > 0)
  let mstr = @utf8.decode(mread)
  assert_true(mstr == manifest)
}

///|
/// 测试 7：写入失败路径（空路径）
test "file_output: invalid path returns error" {
  let data = gen_random(10)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_data = @qr.to_png(qr, 10, 4)
  let png_bytes = png_to_bytes(png_data)
  let code = write_file_impl("", png_bytes)
  assert_true(code != 0)
}

///|
/// 测试 8：读取不存在文件返回空 Bytes
test "file_output: read nonexistent file returns empty" {
  let read_back = read_file_impl("qrflux_nonexistent_file_xyz.png")
  assert_true(read_back.length() == 0)
}

///|
/// 测试 9：parse_pbm_to_gray 边界情况——无效输入返回 None
test "file_output: parse_pbm invalid inputs" {
  assert_true(parse_pbm_to_gray("") is None)
  assert_true(parse_pbm_to_gray("P1") is None)
  assert_true(parse_pbm_to_gray("P2\n3 3\n") is None)
  assert_true(parse_pbm_to_gray("P1\n0 0\n") is None)
  assert_true(parse_pbm_to_gray("P1\nabc def\n") is None)
  assert_true(parse_pbm_to_gray("P1\n3 3\n0 0 0\n") is None)
}

///|
/// 测试 10：覆盖写入——同一文件写入两次，第二次替换第一次
test "file_output: overwrite file" {
  let path = "qrflux_test_overwrite.png"
  let data_a = gen_random(20)
  let qr_a = @qr.encode_binary(data_a, @qr.ecc_medium(), 1)
  let png_a = png_to_bytes(@qr.to_png(qr_a, 10, 4))
  let code_a = write_file_impl(path, png_a)
  assert_true(code_a == 0)
  let read_a = read_file_impl(path)
  assert_true(read_a.length() == png_a.length())
  let data_b = gen_random(50)
  let qr_b = @qr.encode_binary(data_b, @qr.ecc_medium(), 1)
  let png_b = png_to_bytes(@qr.to_png(qr_b, 10, 4))
  let code_b = write_file_impl(path, png_b)
  assert_true(code_b == 0)
  let read_b = read_file_impl(path)
  assert_true(read_b.length() == png_b.length())
  assert_true(read_b.length() != read_a.length())
}

///|
/// 测试 11：深层目录写入——mkdir_impl + write_file_impl 组合
test "file_output: deep directory write" {
  let dir = "qrflux_test_deep/a/b"
  let _ = mkdir_impl(dir)
  let data = gen_random(10)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_bytes = png_to_bytes(@qr.to_png(qr, 10, 4))
  let path = dir + "/frame.png"
  let code = write_file_impl(path, png_bytes)
  assert_true(code == 0)
  let read_back = read_file_impl(path)
  assert_true(read_back.length() > 0)
}

///|
/// 测试 12：变异对照——篡改 PNG 签名字节，解码必须失败
/// 将 PNG 数据的第一个字节（签名 0x89）改为 0xFF，
/// decode_image_gray 应无法识别为 PNG，返回 None。
/// 变异对照：改坏数据 → 锁变红
test "file_output: mutated png fails decode" {
  let data = gen_random(20)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_data = @qr.to_png(qr, 10, 4)
  let png_bytes = png_to_bytes(png_data)
  let path = "qrflux_test_mutated.png"
  let code = write_file_impl(path, png_bytes)
  assert_true(code == 0)
  let original = read_file_impl(path)
  assert_true(original.length() > 0)
  let mutated_data : FixedArray[Int32] = FixedArray::make(png_data.length(), 0)
  for i = 0; i < png_data.length(); i = i + 1 {
    mutated_data[i] = if i == 0 { 0xFF } else { png_data[i] }
  }
  let mutated = png_to_bytes(mutated_data)
  let mcode = write_file_impl(path, mutated)
  assert_true(mcode == 0)
  let read_mutated = read_file_impl(path)
  let decode_ok = match @qr.decode_image_gray(read_mutated) {
    Some(gray) => @qr.decode_from_pixels(gray) is Some(_)
    None => false
  }
  assert_true(!decode_ok)
}

///|
/// 测试 13：PNG 文件内容逐字节验证——写入的 Bytes 与读取的 Bytes 完全匹配
test "file_output: png bytes exact match" {
  let data = gen_random(30)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_bytes = png_to_bytes(@qr.to_png(qr, 10, 4))
  let path = "qrflux_test_exact.png"
  let code = write_file_impl(path, png_bytes)
  assert_true(code == 0)
  let read_back = read_file_impl(path)
  assert_true(read_back.length() == png_bytes.length())
  for i = 0; i < png_bytes.length(); i = i + 1 {
    assert_true(read_back[i] == png_bytes[i])
  }
}

///|
/// 测试 14：写入空 Bytes——0 字节文件
test "file_output: write empty bytes" {
  let path = "qrflux_test_empty.bin"
  let empty = Bytes::make(0, 0)
  let code = write_file_impl(path, empty)
  assert_true(code == 0)
  let read_back = read_file_impl(path)
  assert_true(read_back.length() == 0)
}

///|
/// 测试 15：mkdir_impl 幂等性——对已存在目录再次创建返回 0
test "file_output: mkdir idempotent" {
  let dir = "qrflux_test_mkdir_idem"
  let code1 = mkdir_impl(dir)
  assert_true(code1 == 0)
  let code2 = mkdir_impl(dir)
  assert_true(code2 == 0)
}

///|
/// 测试 16：路径遍历防护——包含 .. 的路径必须被拒绝
test "file_output: path traversal blocked" {
  let data = gen_random(10)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_data = @qr.to_png(qr, 10, 4)
  let png_bytes = png_to_bytes(png_data)
  let code = write_file_impl("../evil.png", png_bytes)
  assert_true(code == -4)
  let code2 = write_file_impl("foo/../../evil.png", png_bytes)
  assert_true(code2 == -4)
  let code3 = mkdir_impl("../evil_dir")
  assert_true(code3 == -4)
  let result = read_file_impl("../../etc/passwd")
  assert_true(result.length() == 0)
}

///|
/// 测试 17：parse_int 溢出防护——超大数字返回 None
test "file_output: parse_int overflow" {
  match parse_int("999999999999") {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
  match parse_int("1000000000") {
    Some(n) => assert_true(n == 1000000000)
    None => assert_true(false)
  }
  match parse_int("9999999999") {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
}

///|
/// 测试 18：delete_file_impl 基本功能——写入后删除，再读取应失败
test "file_output: delete file" {
  let data = gen_random(10)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_data = @qr.to_png(qr, 10, 4)
  let png_bytes = png_to_bytes(png_data)
  let path = "qrflux_test_delete.png"
  let wcode = write_file_impl(path, png_bytes)
  assert_true(wcode == 0)
  let dcode = delete_file_impl(path)
  assert_true(dcode == 0)
  let read_back = read_file_impl(path)
  assert_true(read_back.length() == 0)
}

///|
/// 测试 19：delete_file_impl 幂等性——删除不存在的文件返回 0
test "file_output: delete nonexistent file" {
  let dcode = delete_file_impl("qrflux_test_nonexistent_file.png")
  assert_true(dcode == 0)
}

///|
/// 测试 20：路径遍历防护——delete_file_impl 也拒绝 .. 路径
test "file_output: delete path traversal blocked" {
  let dcode = delete_file_impl("../evil.png")
  assert_true(dcode == -4)
}

///|
/// 测试 21：hex_to_bytes 边界情况——空串、奇数长度、正常输入
test "file_output: hex_to_bytes boundary" {
  match hex_to_bytes("ab") {
    Some(bytes) => {
      assert_true(bytes.length() == 1)
      assert_true(bytes[0] == 0xab)
    }
    None => assert_true(false)
  }
  match hex_to_bytes("") {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
  match hex_to_bytes("abc") {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
  match hex_to_bytes("zz") {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
}

///|
/// 测试 22：split_into_frames 边界——max_payload <= 0 返回空数组
test "file_output: split_into_frames zero payload" {
  let data = FixedArray::make(10, 65)
  let frames = @qr.split_into_frames(data, 0)
  assert_true(frames.length() == 0)
  let frames2 = @qr.split_into_frames(data, -1)
  assert_true(frames2.length() == 0)
}

///|
/// 测试 23：rle_decompress_optimized 截断输入返回空数组
test "file_output: rle_decompress truncated" {
  let truncated = FixedArray::make(1, 255)
  let result = @qr.rle_decompress_optimized(truncated)
  assert_true(result.length() == 0)
  let truncated2 = FixedArray::make(1, 5)
  let result2 = @qr.rle_decompress_optimized(truncated2)
  assert_true(result2.length() == 0)
}

///|
/// 测试 24：encode_qr_image_bytes 三格式正确编码
test "file_output: encode_qr_image_bytes formats" {
  let data = gen_random(10)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let pbm_bytes = encode_qr_image_bytes(qr, "pbm")
  assert_true(pbm_bytes.length() > 0)
  let svg_bytes = encode_qr_image_bytes(qr, "svg")
  assert_true(svg_bytes.length() > 0)
  let png_bytes = encode_qr_image_bytes(qr, "png")
  assert_true(png_bytes.length() > 0)
  let unknown_bytes = encode_qr_image_bytes(qr, "unknown")
  assert_true(unknown_bytes.length() == 0)
}

///|
/// 测试 25：FrameHeader::from_bytes version 校验——错误版本返回 None
test "file_output: frame header bad version" {
  let header = @qr.FrameHeader::make(3, 0, 100, 0x1234)
  let bytes = header.to_bytes()
  bytes[4] = 99
  match @qr.FrameHeader::from_bytes(bytes) {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
}

///|
/// 测试 26：reassemble_frames data_length 上限——超大值返回 None
test "file_output: reassemble_frames data_length limit" {
  let header = @qr.FrameHeader::make(1, 0, 99999999, 0)
  let header_bytes = header.to_bytes()
  let frame = FixedArray::make(20, 0)
  for i = 0; i < 16; i = i + 1 {
    frame[i] = header_bytes[i]
  }
  let frames : Array[FixedArray[Int32]] = [frame]
  match @qr.reassemble_frames(frames) {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
}

///|
/// 测试 27：ColorQREncoder::decode 尺寸不匹配返回 None
test "file_output: color_qr decode size mismatch" {
  let encoder = @qr.ColorQREncoder::new(1)
  let wrong_size_matrix = FixedArray::make(
    10,
    FixedArray::make(10, @qr.color_white()),
  )
  match encoder.decode(wrong_size_matrix) {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
  let right_size_matrix = FixedArray::make(
    21,
    FixedArray::make(21, @qr.color_white()),
  )
  match encoder.decode(right_size_matrix) {
    Some(_) => assert_true(true)
    None => assert_true(false)
  }
}

///|
/// 测试 28：adaptive_binarize_bitmap tile < 8 返回 None
test "file_output: adaptive_binarize tile too small" {
  let gray = FixedArray::make(4, FixedArray::make(4, 128))
  match @qr.adaptive_binarize_bitmap(gray, 4) {
    Some(_) => assert_true(false)
    None => assert_true(true)
  }
}

///|
/// 测试 29：split_into_frames total_frames 超过 65535 返回空数组
test "file_output: split_into_frames too many frames" {
  let data = FixedArray::make(70000, 65)
  let frames = @qr.split_into_frames(data, 1)
  assert_true(frames.length() == 0)
}

///|
/// 测试 30：退化 PNG 落盘往返（磁盘 → 读回 → 图像解码 → 加确定性噪声 → 还原），
/// 附变异对照：把左上 finder 区域涂白后解码必须失败。
test "file_output: degraded png disk roundtrip and finder mutation" {
  let data = gen_random(20)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 1)
  let png_bytes = png_to_bytes(@qr.to_png(qr, 10, 4))
  let path = "qrflux_test_degraded.png"
  let code = write_file_impl(path, png_bytes)
  assert_true(code == 0)
  let read_back = read_file_impl(path)
  assert_true(read_back.length() > 0)
  let gray = match @qr.decode_image_gray(read_back) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  // 注入确定性像素噪声（±40），模拟截图压缩/传感器噪声
  let h = gray.length()
  let noisy : FixedArray[FixedArray[Int32]] = FixedArray::make(
    h,
    FixedArray::make(0, 0),
  )
  let mut s = 20261
  for y = 0; y < h; y = y + 1 {
    noisy[y] = FixedArray::make(gray[y].length(), 0)
    for x = 0; x < gray[y].length(); x = x + 1 {
      s = (s * 1103515245 + 12345) & 0x7FFFFFFF
      let n = (s >> 16) & 0xFFFF
      let noise = n % 81 - 40
      let v = gray[y][x] + noise
      noisy[y][x] = if v < 0 { 0 } else if v > 255 { 255 } else { v }
    }
  }
  match @qr.decode_from_pixels(noisy) {
    Some(decoded) => {
      assert_true(decoded.length() == data.length())
      for i = 0; i < data.length(); i = i + 1 {
        assert_true(decoded[i] == data[i])
      }
    }
    None => assert_true(false)
  }
  // 变异对照：涂白左上 finder 区域 -> 定位不足三个 finder -> 必须失败
  let quiet_px = 4 * 10
  let finder_end = quiet_px + 7 * 10 + 10
  for y = quiet_px; y < h && y < finder_end; y = y + 1 {
    for x = quiet_px; x < noisy[y].length() && x < finder_end; x = x + 1 {
      noisy[y][x] = 255
    }
  }
  assert_true(@qr.decode_from_pixels(noisy) is None)
}

///|
/// 测试 31：--decode-image-file 大图落盘解码（>28KB PNG，绕过命令行 base64 上限），
/// 附变异对照（改坏 PNG 签名必须失败）与缺文件路径。
test "file_output: decode image file large png" {
  let data = gen_random(50)
  let qr = @qr.encode_binary(data, @qr.ecc_medium(), 5)
  let png_data = @qr.to_png(qr, 10, 4)
  let png_bytes = png_to_bytes(png_data)
  // Base64 of >21KB binary exceeds ~28KB; file path avoids the CLI limit.
  assert_true(png_bytes.length() > 21000)
  let path = "qrflux_test_large.png"
  assert_true(write_file_impl(path, png_bytes) == 0)
  match decode_image_file(path) {
    Some(decoded) => {
      assert_true(decoded.length() == data.length())
      for i = 0; i < data.length(); i = i + 1 {
        assert_true(decoded[i] == data[i])
      }
    }
    None => assert_true(false)
  }
  // 变异对照：改坏 PNG 签名字节后落盘，decode_image_file 必须返回 None
  let corrupted : FixedArray[Int32] = FixedArray::make(png_data.length(), 0)
  for i = 0; i < png_data.length(); i = i + 1 {
    corrupted[i] = if i == 0 { 0x00 } else { png_data[i] }
  }
  let bad_path = "qrflux_test_large_bad.png"
  assert_true(write_file_impl(bad_path, png_to_bytes(corrupted)) == 0)
  assert_true(decode_image_file(bad_path) is None)
  // 不存在的文件 / 空文件 -> None
  assert_true(decode_image_file("qrflux_test_missing_image.png") is None)
  let empty_path = "qrflux_test_empty_image.png"
  assert_true(write_file_impl(empty_path, Bytes::make(0, 0)) == 0)
  assert_true(decode_image_file(empty_path) is None)
  // --decode-image-file 参数解析：正常路径与缺值路径都不崩溃
  run_cli(["cmd/main", "--decode-image-file", path])
  run_cli(["cmd/main", "--decode-image-file"])
}

///|
/// 测试 32：--file 二进制输入：任意字节落盘 → 读回 → 编码数据一致；
/// 与 --text 冲突 / 缺文件 / 缺值路径不崩溃。
test "file_output: file encode input binary" {
  let data = gen_random(64)
  data[0] = 0x00
  data[1] = 0xFF
  let path = "qrflux_test_input.bin"
  assert_true(write_file_impl(path, png_to_bytes(data)) == 0)
  let read_back = read_file_impl(path)
  let converted = input_bytes_to_i32(read_back)
  assert_true(converted.length() == data.length())
  for i = 0; i < data.length(); i = i + 1 {
    assert_true(converted[i] == data[i])
  }
  run_cli([
    "cmd/main", "--file", path, "--encode-static", "--format", "hex", "--ecl", "L",
  ])
  run_cli(["cmd/main", "--file", path, "--text", "x"])
  run_cli(["cmd/main", "--file", "qrflux_test_missing_input.bin"])
  run_cli(["cmd/main", "--file"])
}

///|
/// 测试 33：--decode-image-dir 动态多帧目录批量解码 → 重组；
/// 附缺目录 / 非图片文件忽略 / 坏帧变异对照。
test "file_output: decode image dir dynamic frames" {
  let data = gen_random(100)
  let frames = @qr.split_into_frames(data, 50)
  let total = frames.length()
  assert_true(total >= 2)
  let dir = "qrflux_test_frames_dir"
  let _ = mkdir_impl(dir)
  for i = 0; i < total; i = i + 1 {
    let qr = @qr.encode_binary(frames[i], @qr.ecc_medium(), 1)
    let path = dir + "/frame_" + frame_num_str(i) + ".png"
    assert_true(write_file_impl(path, png_to_bytes(@qr.to_png(qr, 10, 4))) == 0)
  }
  let note = dir + "/note.txt"
  assert_true(write_file_impl(note, @utf8.encode("ignore me")) == 0)
  match decode_image_dir(dir) {
    Some(pair) => {
      let decoded = pair.0
      let frame_count = pair.1
      assert_true(frame_count == total)
      assert_true(decoded.length() == data.length())
      for i = 0; i < data.length(); i = i + 1 {
        assert_true(decoded[i] == data[i])
      }
    }
    None => assert_true(false)
  }
  assert_true(decode_image_dir("qrflux_test_no_such_dir") is None)
  run_cli(["cmd/main", "--decode-image-dir", dir])
  run_cli(["cmd/main", "--decode-image-dir"])
  // 变异对照：改坏第 0 帧 PNG 签名 -> 解码必须失败
  let bad_png = @qr.to_png(
    @qr.encode_binary(frames[0], @qr.ecc_medium(), 1),
    10,
    4,
  )
  bad_png[0] = 0x00
  assert_true(
    write_file_impl(dir + "/frame_000.png", png_to_bytes(bad_png)) == 0,
  )
  assert_true(decode_image_dir(dir) is None)
}
