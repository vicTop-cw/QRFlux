/// Coverage-closure blackbox tests for public error/degenerate branches in
/// stream, package, strategy, color_qr, decode_qr and the image entry.
/// Reuses helpers from the other blackbox test files (same test package).

///|
test "coverage: split_into_frames guards" {
  let data = FixedArray::make(10, 65)
  assert_true(@qr.split_into_frames(data, 0).length() == 0)
  assert_true(@qr.split_into_frames(data, -5).length() == 0)
  // 70000 frames would exceed the 16-bit total_frames field.
  let big = FixedArray::make(70000, 65)
  assert_true(@qr.split_into_frames(big, 1).length() == 0)
}

///|
test "coverage: reassemble_frames rejects absurd data_length" {
  let header = @qr.FrameHeader::make(1, 0, 99999999, 0)
  let hb = header.to_bytes()
  let frame = FixedArray::make(20, 0)
  let n = if hb.length() < 20 { hb.length() } else { 20 }
  for i = 0; i < n; i = i + 1 {
    frame[i] = hb[i]
  }
  let frames : Array[FixedArray[Int32]] = [frame]
  assert_true(@qr.reassemble_frames(frames) is None)
}

///|
test "coverage: package header negative length and truncated payload" {
  let data = FixedArray::make(10, 66)
  let pkg = @qr.package_with_header(data, 0, false)
  let hdr = FixedArray::make(32, 0)
  for i = 0; i < 32; i = i + 1 {
    hdr[i] = pkg[i]
  }
  // High byte 0x80 -> negative data_length.
  hdr[7] = 0x80
  assert_true(@qr.PackageHeader::from_bytes(hdr) is None)
  assert_true(@qr.unpackage_from_header(hdr) is None)
  // Truncated payload: drop the last byte of a valid package.
  let short = FixedArray::make(pkg.length() - 1, 0)
  for i = 0; i < short.length(); i = i + 1 {
    short[i] = pkg[i]
  }
  assert_true(@qr.unpackage_from_header(short) is None)
}

///|
test "coverage: rle_decompress trailing byte and empty savings" {
  let truncated = FixedArray::make(1, 5)
  assert_true(@qr.rle_decompress(truncated).length() == 0)
  let empty = FixedArray::make(0, 0)
  let result = @qr.auto_compress(empty)
  assert_true(@qr.get_savings_percent(result) == 0.0)
}

///|
test "coverage: color qr decoder rejects bad matrix shapes" {
  let encoder = @qr.ColorQREncoder::new(1)
  let too_few = FixedArray::make(10, FixedArray::make(21, @qr.color_white()))
  assert_true(encoder.decode(too_few) is None)
  let bad_row = FixedArray::make(21, FixedArray::make(21, @qr.color_white()))
  bad_row[3] = FixedArray::make(20, @qr.color_white())
  assert_true(encoder.decode(bad_row) is None)
}

///|
test "coverage: decode_qr rejects illegal matrix size" {
  let m = FixedArray::make(10, FixedArray::make(10, 0))
  assert_true(@qr.decode_qr(m) is None)
}

///|
test "coverage: adaptive binarize clamps out-of-range pixels" {
  // 16x16 alternating columns at -100 / 300 (clamped to 0 / 255).
  let g : FixedArray[FixedArray[Int32]] = FixedArray::make(
    16,
    FixedArray::make(16, 0),
  )
  for y = 0; y < 16; y = y + 1 {
    g[y] = FixedArray::make(16, 0)
    for x = 0; x < 16; x = x + 1 {
      g[y][x] = if x % 2 == 0 { -100 } else { 300 }
    }
  }
  let bits = match @qr.adaptive_binarize_bitmap(g, 8) {
    Some(b) => b
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(bits[0][0] == true)
  assert_true(bits[0][1] == false)
}

///|
test "coverage: decode_image_gray dispatches BMP" {
  let pix : Array[Int32] = [0xFFFFFF]
  let bmp = bmp_build(1, 1, 24, [], pix, false)
  let gray = match @qr.decode_image_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray.length() == 1)
  assert_true(gray[0].length() == 1)
  assert_true(gray[0][0] == 255)
}

///|
test "coverage: png out-of-bounds chunk length and bad PLTE length" {
  let data = img_bytes([141, 142])
  let gray = ire_small_qr_gray(data)
  // IHDR length bytes at 8..11; set high-ish byte so len > file size.
  let huge = ire_build_png(gray, 0, 8, 0, false, false)
  huge[9] = 0x40
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(huge)) is None)
  // Palette PNG whose PLTE chunk has 2 bytes (not a multiple of 3).
  let out : Array[Int32] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  let ihdr : Array[Int32] = []
  ire_push_be32(ihdr, 1)
  ire_push_be32(ihdr, 1)
  ihdr.push(8)
  ihdr.push(3)
  ihdr.push(0)
  ihdr.push(0)
  ihdr.push(0)
  ire_append_chunk(out, "IHDR", ihdr)
  ire_append_chunk(out, "PLTE", [0, 0])
  ire_append_chunk(out, "IDAT", ire_zlib_stored([0, 0]))
  ire_append_chunk(out, "IEND", [])
  assert_true(
    @qr.decode_image_gray(@qr.bytes_of_i32(FixedArray::from_array(out))) is None,
  )
}

///|
test "coverage: png invalid palette index rejected" {
  let out : Array[Int32] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  let ihdr : Array[Int32] = []
  ire_push_be32(ihdr, 1)
  ire_push_be32(ihdr, 1)
  ihdr.push(8)
  ihdr.push(3)
  ihdr.push(0)
  ihdr.push(0)
  ihdr.push(0)
  ire_append_chunk(out, "IHDR", ihdr)
  // Only 2 palette entries (indices 0..1), pixel index 5 is invalid.
  ire_append_chunk(out, "PLTE", [0, 0, 0, 255, 255, 255])
  ire_append_chunk(out, "IDAT", ire_zlib_stored([0, 5]))
  ire_append_chunk(out, "IEND", [])
  assert_true(
    @qr.decode_image_gray(@qr.bytes_of_i32(FixedArray::from_array(out))) is None,
  )
}

///|
test "coverage: png interlaced tiny image skips empty passes" {
  let gray = FixedArray::make(1, FixedArray::make(1, 255))
  let png = ire_build_png_interlaced(gray, 0)
  let decoded = match @qr.decode_png_gray(@qr.bytes_of_i32(png)) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(decoded.length() == 1)
  assert_true(decoded[0].length() == 1)
  assert_true(decoded[0][0] == 255)
}

///|
test "coverage: bmp palette count branches" {
  let bmp8 = bmp_build(2, 1, 8, [0x000000, 0xFFFFFF], [0, 1], false)
  // ColorsUsed == 0 -> full 256-entry table expected; file too short.
  let used_zero = bmp_with_byte(bmp8, 46, 0)
  assert_true(@qr.decode_bmp_gray(used_zero) is None)
  // ColorsUsed > 2^bpp -> clamped to 256; still too short.
  let used_big = bmp_with_byte(bmp_with_byte(bmp8, 46, 0xFF), 47, 0x01)
  assert_true(@qr.decode_bmp_gray(used_big) is None)
}

///|
test "coverage: bmp RLE odd-padding past EOF rejected" {
  // RLE8 absolute 3 pixels (odd) with the pad byte missing.
  let rle8 = bmp_build_rle(4, 1, 8, 1, [0, 3, 1, 0, 1])
  assert_true(@qr.decode_bmp_gray(rle8) is None)
  // RLE4 absolute 5 pixels -> 3 bytes (odd) with the pad byte missing.
  let rle4 = bmp_build_rle(4, 1, 4, 2, [0, 5, 0x10, 0x00, 0x10])
  assert_true(@qr.decode_bmp_gray(rle4) is None)
}
