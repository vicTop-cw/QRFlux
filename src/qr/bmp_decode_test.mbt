/// Tests for the BMP decoder: hand-built BMPs with known pixels,
/// round-tripped through decode_bmp_gray, plus rejection cases.

///|
/// Write a little-endian 32-bit value (two's complement for negatives).
fn bmp_w32(buf : Buffer, v : Int32) -> Unit {
  buf.write_byte((v & 0xFF).to_byte())
  buf.write_byte(((v >> 8) & 0xFF).to_byte())
  buf.write_byte(((v >> 16) & 0xFF).to_byte())
  buf.write_byte(((v >> 24) & 0xFF).to_byte())
}

///|
/// Write a little-endian 16-bit value.
fn bmp_w16(buf : Buffer, v : Int32) -> Unit {
  buf.write_byte((v & 0xFF).to_byte())
  buf.write_byte(((v >> 8) & 0xFF).to_byte())
}

///|
/// Build a BMP file from image-space pixels (row-major, top-down
/// semantics). pix encodes each pixel as: 24/32 bpp -> r<<16|g<<8|b,
/// bpp<=8 -> palette index.
fn bmp_build(
  width : Int32,
  height : Int32,
  bpp : Int32,
  palette : Array[Int32],
  pix : Array[Int32],
  top_down : Bool,
) -> Bytes {
  let palette_count = if bpp <= 8 { palette.length() } else { 0 }
  let palette_size = palette_count * 4
  let row_len = (width * bpp + 7) / 8
  let stride = (row_len + 3) / 4 * 4
  let data_offset = 14 + 40 + palette_size
  let buf = Buffer()
  // BITMAPFILEHEADER
  buf.write_byte(b'B')
  buf.write_byte(b'M')
  bmp_w32(buf, data_offset + stride * height)
  bmp_w32(buf, 0)
  bmp_w32(buf, data_offset)
  // BITMAPINFOHEADER
  bmp_w32(buf, 40)
  bmp_w32(buf, width)
  bmp_w32(buf, if top_down { -height } else { height })
  bmp_w16(buf, 1)
  bmp_w16(buf, bpp)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, palette_count)
  bmp_w32(buf, 0)
  // palette (BGRX)
  for i = 0; i < palette_count; i = i + 1 {
    let c = palette[i]
    buf.write_byte((c & 0xFF).to_byte())
    buf.write_byte(((c >> 8) & 0xFF).to_byte())
    buf.write_byte(((c >> 16) & 0xFF).to_byte())
    buf.write_byte(b'\x00')
  }
  // pixel rows: file stores bottom-up unless top_down
  for row = 0; row < height; row = row + 1 {
    let y = if top_down { row } else { height - 1 - row }
    if bpp == 24 || bpp == 32 {
      for x = 0; x < width; x = x + 1 {
        let v = pix[y * width + x]
        buf.write_byte((v & 0xFF).to_byte())
        buf.write_byte(((v >> 8) & 0xFF).to_byte())
        buf.write_byte(((v >> 16) & 0xFF).to_byte())
        if bpp == 32 {
          buf.write_byte(b'\xFF')
        }
      }
    } else if bpp == 8 {
      for x = 0; x < width; x = x + 1 {
        buf.write_byte((pix[y * width + x] & 0xFF).to_byte())
      }
    } else {
      // bpp == 1: packed bits, MSB first
      for byte_i = 0; byte_i < row_len; byte_i = byte_i + 1 {
        let mut byte_val = 0
        for bit_i = 0; bit_i < 8; bit_i = bit_i + 1 {
          let x = byte_i * 8 + bit_i
          if x < width && pix[y * width + x] != 0 {
            byte_val = byte_val | (1 << (7 - bit_i))
          }
        }
        buf.write_byte(byte_val.to_byte())
      }
    }
    for p = row_len; p < stride; p = p + 1 {
      buf.write_byte(b'\x00')
    }
  }
  buf.to_bytes()
}

///|
/// Return a copy of `bmp` with the byte at `idx` replaced.
fn bmp_with_byte(bmp : Bytes, idx : Int32, val : Int32) -> Bytes {
  let n = bmp.length()
  let arr : FixedArray[Byte] = FixedArray::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    arr[i] = bmp[i]
  }
  if idx >= 0 && idx < n {
    arr[idx] = (val & 0xFF).to_byte()
  }
  Bytes::from_array(arr)
}

///|
/// Return a truncated copy of `bmp` keeping only the first `keep` bytes.
fn bmp_truncated(bmp : Bytes, keep : Int32) -> Bytes {
  let n = bmp.length()
  let k = if keep < 0 { 0 } else if keep > n { n } else { keep }
  let arr : FixedArray[Byte] = FixedArray::make(k, b'\x00')
  for i = 0; i < k; i = i + 1 {
    arr[i] = bmp[i]
  }
  Bytes::from_array(arr)
}

///|
/// Expected luma for an RGB triple, matching the decoder's formula.
fn bmp_luma(r : Int32, g : Int32, b : Int32) -> Int32 {
  (r * 299 + g * 587 + b * 114) / 1000
}

///|
test "bmp 24bit bottom-up roundtrip" {
  // 3x2 image, top-down semantics: row0 = R,G,B; row1 = white,black,white
  let pix : Array[Int32] = [
    0xFF0000, 0x00FF00, 0x0000FF, 0xFFFFFF, 0x000000, 0xFFFFFF,
  ]
  let bmp = bmp_build(3, 2, 24, [], pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => abort("24-bit BMP decode failed")
  }
  assert_true(gray.length() == 2)
  assert_true(gray[0][0] == bmp_luma(255, 0, 0))
  assert_true(gray[0][1] == bmp_luma(0, 255, 0))
  assert_true(gray[0][2] == bmp_luma(0, 0, 255))
  assert_true(gray[1][0] == bmp_luma(255, 255, 255))
  assert_true(gray[1][1] == 0)
  assert_true(gray[1][2] == bmp_luma(255, 255, 255))
}

///|
test "bmp 32bit bgra roundtrip" {
  let pix : Array[Int32] = [0x0000FF, 0xFFFFFF]
  let bmp = bmp_build(2, 1, 32, [], pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => abort("32-bit BMP decode failed")
  }
  assert_true(gray.length() == 1)
  assert_true(gray[0][0] == bmp_luma(0, 0, 255))
  assert_true(gray[0][1] == bmp_luma(255, 255, 255))
}

///|
test "bmp 8bit palette roundtrip" {
  // palette: 0=black 1=white 2=mid-gray
  let palette : Array[Int32] = [0x000000, 0xFFFFFF, 0x808080]
  // 4x1 image: black white gray white
  let pix : Array[Int32] = [0, 1, 2, 1]
  let bmp = bmp_build(4, 1, 8, palette, pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => abort("8-bit BMP decode failed")
  }
  assert_true(gray.length() == 1)
  assert_true(gray[0][0] == 0)
  assert_true(gray[0][1] == 255)
  assert_true(gray[0][2] == bmp_luma(128, 128, 128))
  assert_true(gray[0][3] == 255)
}

///|
test "bmp 1bit mono stripes" {
  // palette: 0=white 1=black; alternating 8x8 stripe pattern
  let palette : Array[Int32] = [0xFFFFFF, 0x000000]
  let pix : Array[Int32] = []
  for y = 0; y < 8; y = y + 1 {
    for x = 0; x < 8; x = x + 1 {
      pix.push(if y % 2 == 0 { 1 } else { 0 })
    }
  }
  let bmp = bmp_build(8, 8, 1, palette, pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => abort("1-bit BMP decode failed")
  }
  assert_true(gray.length() == 8)
  assert_true(gray[0][0] == 0)
  assert_true(gray[1][0] == 255)
  assert_true(gray[7][7] == 255)
}

///|
test "bmp top-down negative height" {
  let pix : Array[Int32] = [0xFF0000, 0x00FF00]
  // top_down: file rows appear in image order
  let bmp = bmp_build(2, 1, 24, [], pix, true)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => abort("top-down BMP decode failed")
  }
  assert_true(gray[0][0] == bmp_luma(255, 0, 0))
  assert_true(gray[0][1] == bmp_luma(0, 255, 0))
}

///|
test "bmp bad signature returns None" {
  let pix : Array[Int32] = [0xFFFFFF]
  let bmp = bmp_build(1, 1, 24, [], pix, false)
  let corrupt = bmp_with_byte(bmp, 0, 0x00)
  assert_true(@qr.decode_bmp_gray(corrupt) is None)
}

///|
/// Mechanism check: BI_RLE8 with a non-8bpp bitmap must still be rejected
/// (invalid bpp/compression pairing must never be mis-decoded).
test "bmp RLE compression with wrong bpp rejected" {
  let pix : Array[Int32] = [0xFFFFFF]
  let bmp = bmp_build(1, 1, 24, [], pix, false)
  let corrupt = bmp_with_byte(bmp, 30, 1)
  assert_true(@qr.decode_bmp_gray(corrupt) is None)
}

///|
test "bmp 16bpp 555 default roundtrip" {
  let pix : Array[Int32] = [0x7FFF, 0x0000, 0x0000, 0x7FFF]
  let bmp = bmp_build_16(2, 2, 0, [], pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray[0][0] == 255)
  assert_true(gray[0][1] == 0)
  assert_true(gray[1][0] == 0)
  assert_true(gray[1][1] == 255)
}

///|
test "bmp 16bpp bitfields 565 roundtrip" {
  let pix : Array[Int32] = [0xFFFF, 0x0000, 0x0000, 0xF800]
  let bmp = bmp_build_16(2, 2, 3, [0xF800, 0x07E0, 0x001F], pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray[0][0] == 255)
  assert_true(gray[0][1] == 0)
  assert_true(gray[1][0] == 0)
  // pure red -> luma 76
  assert_true(gray[1][1] == 76)
}

///|
test "bmp RLE8 roundtrip" {
  // 4x2: top row = black,black,white,white; bottom row = all white.
  // RLE draws bottom-up, so the bottom row is encoded first.
  let enc : Array[Int32] = [
    4, 1, 0, 0, // 4 white pixels, end of line
     2, 0, 2, 1, 0, 0, // 2 black + 2 white, end of line
     0, 1, // end of bitmap
  ]
  let bmp = bmp_build_rle(4, 2, 8, 1, enc)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray[0][0] == 0)
  assert_true(gray[0][1] == 0)
  assert_true(gray[0][2] == 255)
  assert_true(gray[0][3] == 255)
  assert_true(gray[1][0] == 255)
  assert_true(gray[1][3] == 255)
}

///|
test "bmp RLE4 roundtrip" {
  // 4x2: bottom row all white (0x11 alternates index 1), top row
  // [white, black, white, black] (0x10 alternates 1,0).
  let enc : Array[Int32] = [
    4, 0x11, 0, 0, // bottom row: 4 white pixels
     4, 0x10, 0, 0, // top row: white, black, white, black
     0, 1,
  ]
  let bmp = bmp_build_rle(4, 2, 4, 2, enc)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray[0][0] == 255)
  assert_true(gray[0][1] == 0)
  assert_true(gray[0][2] == 255)
  assert_true(gray[0][3] == 0)
  assert_true(gray[1][0] == 255)
  assert_true(gray[1][3] == 255)
}

///|
/// Mutation control: a truncated RLE stream (no EOB, missing second byte)
/// must return None instead of a partially decoded image.
test "bmp RLE8 truncated returns None" {
  let enc : Array[Int32] = [4, 1, 0, 0, 2]
  let bmp = bmp_build_rle(4, 2, 8, 1, enc)
  assert_true(@qr.decode_bmp_gray(bmp) is None)
}

///|
test "bmp truncated returns None" {
  let pix : Array[Int32] = [0xFFFFFF, 0x000000, 0xFF0000, 0x00FF00]
  let bmp = bmp_build(2, 2, 24, [], pix, false)
  assert_true(@qr.decode_bmp_gray(bmp_truncated(bmp, 20)) is None)
}

///|
/// Build a 16bpp BMP (BI_RGB default 555 or BI_BITFIELDS masks).
fn bmp_build_16(
  width : Int32,
  height : Int32,
  compression : Int32,
  masks : Array[Int32],
  pix16 : Array[Int32],
  top_down : Bool,
) -> Bytes {
  let has_masks = compression == 3 || compression == 6
  let mask_bytes = if has_masks { 12 } else { 0 }
  let data_offset = 14 + 40 + mask_bytes
  let row_len = width * 2
  let stride = (row_len + 3) / 4 * 4
  let buf = Buffer()
  buf.write_byte(b'B')
  buf.write_byte(b'M')
  bmp_w32(buf, data_offset + stride * height)
  bmp_w32(buf, 0)
  bmp_w32(buf, data_offset)
  bmp_w32(buf, 40)
  bmp_w32(buf, width)
  bmp_w32(buf, if top_down { -height } else { height })
  bmp_w16(buf, 1)
  bmp_w16(buf, 16)
  bmp_w32(buf, compression)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  if has_masks {
    for i = 0; i < 3; i = i + 1 {
      bmp_w32(buf, if i < masks.length() { masks[i] } else { 0 })
    }
  }
  for row = 0; row < height; row = row + 1 {
    let y = if top_down { row } else { height - 1 - row }
    for x = 0; x < width; x = x + 1 {
      bmp_w16(buf, pix16[y * width + x])
    }
    for p = row_len; p < stride; p = p + 1 {
      buf.write_byte(b'\x00')
    }
  }
  buf.to_bytes()
}

///|
/// Build an RLE8/RLE4 BMP with a 2-entry palette (black, white).
fn bmp_build_rle(
  width : Int32,
  height : Int32,
  bpp : Int32,
  compression : Int32,
  enc : Array[Int32],
) -> Bytes {
  let palette : Array[Int32] = [0x000000, 0xFFFFFF]
  let data_offset = 14 + 40 + palette.length() * 4
  let buf = Buffer()
  buf.write_byte(b'B')
  buf.write_byte(b'M')
  bmp_w32(buf, data_offset + enc.length())
  bmp_w32(buf, 0)
  bmp_w32(buf, data_offset)
  bmp_w32(buf, 40)
  bmp_w32(buf, width)
  bmp_w32(buf, height)
  bmp_w16(buf, 1)
  bmp_w16(buf, bpp)
  bmp_w32(buf, compression)
  bmp_w32(buf, 0)
  bmp_w32(buf, enc.length())
  bmp_w32(buf, 0)
  bmp_w32(buf, palette.length())
  bmp_w32(buf, 0)
  for i = 0; i < palette.length(); i = i + 1 {
    let c = palette[i]
    buf.write_byte((c & 0xFF).to_byte())
    buf.write_byte(((c >> 8) & 0xFF).to_byte())
    buf.write_byte(((c >> 16) & 0xFF).to_byte())
    buf.write_byte(b'\x00')
  }
  for i = 0; i < enc.length(); i = i + 1 {
    buf.write_byte((enc[i] & 0xFF).to_byte())
  }
  buf.to_bytes()
}
