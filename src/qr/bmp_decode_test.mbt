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
    } else if bpp == 4 {
      // 4bpp packed palette indices, high nibble first
      for x2 = 0; x2 < width; x2 = x2 + 2 {
        let hi = pix[y * width + x2] & 0xF
        let lo = if x2 + 1 < width { pix[y * width + x2 + 1] & 0xF } else { 0 }
        buf.write_byte(((hi << 4) | lo).to_byte())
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

///|
/// Build a 32bpp BI_BITFIELDS BMP with custom masks and ARGB-style pixels.
fn bmp_build_32_bf(
  width : Int32,
  height : Int32,
  masks : Array[Int32],
  pix32 : Array[Int32],
  top_down : Bool,
) -> Bytes {
  let data_offset = 14 + 40 + 12
  let buf = Buffer()
  buf.write_byte(b'B')
  buf.write_byte(b'M')
  bmp_w32(buf, data_offset + width * 4 * height)
  bmp_w32(buf, 0)
  bmp_w32(buf, data_offset)
  bmp_w32(buf, 40)
  bmp_w32(buf, width)
  bmp_w32(buf, if top_down { -height } else { height })
  bmp_w16(buf, 1)
  bmp_w16(buf, 32)
  bmp_w32(buf, 3) // BI_BITFIELDS
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  bmp_w32(buf, 0)
  for i = 0; i < 3; i = i + 1 {
    bmp_w32(buf, if i < masks.length() { masks[i] } else { 0 })
  }
  for row = 0; row < height; row = row + 1 {
    let y = if top_down { row } else { height - 1 - row }
    for x = 0; x < width; x = x + 1 {
      bmp_w32(buf, pix32[y * width + x])
    }
  }
  buf.to_bytes()
}

///|
test "bmp 4bpp palette roundtrip" {
  // 4x2: top row indices 0,1,0,1; bottom row 1,1,1,1
  let palette : Array[Int32] = [0x000000, 0xFFFFFF]
  let pix : Array[Int32] = [0, 1, 0, 1, 1, 1, 1, 1]
  let bmp = bmp_build(4, 2, 4, palette, pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray[0][0] == 0)
  assert_true(gray[0][1] == 255)
  assert_true(gray[0][2] == 0)
  assert_true(gray[0][3] == 255)
  assert_true(gray[1][0] == 255)
  assert_true(gray[1][3] == 255)
}

///|
test "bmp 32bpp bitfields roundtrip" {
  let masks : Array[Int32] = [0x00FF0000, 0x0000FF00, 0x000000FF]
  let pix : Array[Int32] = [0x00FFFFFF, 0x00FF0000, 0x00000000, 0x0000FF00]
  let bmp = bmp_build_32_bf(2, 2, masks, pix, false)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray[0][0] == 255)
  assert_true(gray[0][1] == 76) // pure red
  assert_true(gray[1][0] == 0)
  assert_true(gray[1][1] == 149) // pure green
}

///|
test "bmp RLE8 absolute mode with odd padding" {
  let enc : Array[Int32] = [
    0, 3, 1, 0, 1, 0, // absolute 3 pixels [1,0,1] + pad byte
     1, 0, // 1 black pixel
     0, 0, 0, 1,
  ]
  let bmp = bmp_build_rle(4, 1, 8, 1, enc)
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
}

///|
test "bmp RLE4 absolute mode with odd padding" {
  let enc : Array[Int32] = [
    0, 5, 0x10, 0x00, 0x10, 0, // absolute 5 pixels [1,0,0,0,1] + pad
     1, 0x10, // 1 white pixel (high nibble 1)
     0, 0, 0, 1,
  ]
  let bmp = bmp_build_rle(6, 1, 4, 2, enc)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray[0][0] == 255)
  assert_true(gray[0][1] == 0)
  assert_true(gray[0][2] == 0)
  assert_true(gray[0][3] == 0)
  assert_true(gray[0][4] == 255)
  assert_true(gray[0][5] == 255)
}

///|
test "bmp RLE8 delta command" {
  // Delta (0,+1) moves up one row, then draw 2 black + 2 white on top row.
  let enc : Array[Int32] = [0, 2, 0, 1, 2, 0, 2, 1, 0, 0, 0, 1]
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
  // Bottom row untouched -> default white.
  assert_true(gray[1][0] == 255)
}

///|
test "bmp RLE8 overflowing runs are clipped" {
  // 2x1 image; stream paints 5 pixels and an extra out-of-range row.
  let enc : Array[Int32] = [5, 1, 0, 0, 2, 0, 0, 0, 0, 1]
  let bmp = bmp_build_rle(2, 1, 8, 1, enc)
  let gray = match @qr.decode_bmp_gray(bmp) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gray.length() == 1)
  assert_true(gray[0][0] == 255)
  assert_true(gray[0][1] == 255)
}

///|
test "bmp RLE truncations rejected (mutation controls)" {
  // RLE8 absolute claims 5 bytes but only 2 available.
  assert_true(
    @qr.decode_bmp_gray(bmp_build_rle(4, 1, 8, 1, [0, 5, 1, 2])) is None,
  )
  // RLE4 absolute claims 5 pixels (3 bytes) but only 1 provided.
  assert_true(
    @qr.decode_bmp_gray(bmp_build_rle(4, 1, 4, 2, [0, 5, 0x10])) is None,
  )
  // Delta command missing its dy byte.
  assert_true(@qr.decode_bmp_gray(bmp_build_rle(4, 1, 8, 1, [0, 2, 0])) is None)
}

///|
/// Mutation controls: malformed/unsupported BMP headers must be rejected.
test "bmp malformed headers rejected (mutation controls)" {
  let pix24 : Array[Int32] = [0xFFFFFF]
  let bmp24 = bmp_build(1, 1, 24, [], pix24, false)
  // header_size < 40
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(bmp24, 14, 20)) is None)
  // width 0
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(bmp24, 18, 0)) is None)
  // height 0
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(bmp24, 22, 0)) is None)
  // invalid compression 7
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(bmp24, 30, 7)) is None)
  // invalid bpp 12
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(bmp24, 28, 12)) is None)
  // BI_BITFIELDS with 24bpp
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(bmp24, 30, 3)) is None)
  // Palette table truncated (8bpp, 2 entries; keep 58 of 66 bytes)
  let bmp8 = bmp_build(2, 1, 8, [0x000000, 0xFFFFFF], [0, 1], false)
  assert_true(@qr.decode_bmp_gray(bmp_truncated(bmp8, 58)) is None)
  // Uncompressed pixel data truncated (2x2 24bpp needs 54+16=70)
  let bmp2 = bmp_build(2, 2, 24, [], [0xFFFFFF, 0, 0, 0xFFFFFF], false)
  assert_true(@qr.decode_bmp_gray(bmp_truncated(bmp2, 60)) is None)
  // Bitfields with a zero mask
  let bf_zero = bmp_build_16(1, 1, 3, [0, 0x07E0, 0x001F], [0], false)
  assert_true(@qr.decode_bmp_gray(bf_zero) is None)
  // Bitfields file shorter than masks (needs 66 bytes)
  let bf_ok = bmp_build_16(1, 1, 3, [0xF800, 0x07E0, 0x001F], [0], false)
  assert_true(@qr.decode_bmp_gray(bmp_truncated(bf_ok, 60)) is None)
  // RLE8 with 4bpp and RLE4 with 8bpp
  assert_true(@qr.decode_bmp_gray(bmp_build_rle(2, 1, 4, 1, [0, 1])) is None)
  assert_true(@qr.decode_bmp_gray(bmp_build_rle(2, 1, 8, 2, [0, 1])) is None)
  // RLE with data_offset past EOF
  let rle_ok = bmp_build_rle(4, 1, 8, 1, [4, 1, 0, 0, 0, 1])
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(rle_ok, 10, 0xFF)) is None)
}

///|
/// Return a copy of an RLE BMP with height negated (top-down).
fn bmp_neg_height(bmp : Bytes, height : Int32) -> Bytes {
  let neg = -height
  let a = bmp_with_byte(bmp, 22, neg & 0xFF)
  let b = bmp_with_byte(a, 23, (neg >> 8) & 0xFF)
  let c = bmp_with_byte(b, 24, (neg >> 16) & 0xFF)
  bmp_with_byte(c, 25, (neg >> 24) & 0xFF)
}

///|
/// Palette index >= palette_count must fall back to white (255) on every
/// decoding path (BI_RGB 1/4/8bpp and RLE8/RLE4 run/absolute).
test "bmp palette out-of-range falls back to 255" {
  // 8bpp BI_RGB: ColorsUsed=1 but pixel index 1 is used.
  let bmp8 = bmp_build(2, 1, 8, [0x000000, 0xFFFFFF], [0, 1], false)
  let g8 = match @qr.decode_bmp_gray(bmp_with_byte(bmp8, 46, 1)) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(g8[0][0] == 0)
  assert_true(g8[0][1] == 255)
  // 4bpp BI_RGB
  let bmp4 = bmp_build(4, 1, 4, [0x000000, 0xFFFFFF], [0, 1, 0, 1], false)
  let g4 = match @qr.decode_bmp_gray(bmp_with_byte(bmp4, 46, 1)) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(g4[0][0] == 0)
  assert_true(g4[0][1] == 255)
  assert_true(g4[0][2] == 0)
  assert_true(g4[0][3] == 255)
  // 1bpp mono BI_RGB
  let bmp1 = bmp_build(2, 1, 1, [0x000000, 0xFFFFFF], [0, 1], false)
  let g1 = match @qr.decode_bmp_gray(bmp_with_byte(bmp1, 46, 1)) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(g1[0][0] == 0)
  assert_true(g1[0][1] == 255)
  // RLE8 run path
  let rle8 = bmp_build_rle(2, 1, 8, 1, [2, 1, 0, 0, 0, 1])
  let gr8 = match @qr.decode_bmp_gray(bmp_with_byte(rle8, 46, 1)) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(gr8[0][0] == 255)
  assert_true(gr8[0][1] == 255)
  // RLE8 absolute path (3 pixels, odd pad byte)
  let rle8a = bmp_build_rle(3, 1, 8, 1, [0, 3, 1, 1, 1, 0, 0, 0, 0, 1])
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(rle8a, 46, 1)) is Some(_))
  // RLE4 absolute path (3 pixels, 2 packed bytes)
  let rle4a = bmp_build_rle(3, 1, 4, 2, [0, 3, 0x11, 0x11, 0, 0, 0, 1])
  assert_true(@qr.decode_bmp_gray(bmp_with_byte(rle4a, 46, 1)) is Some(_))
}

///|
/// Top-down (negative height) RLE decoding for run and absolute paths.
test "bmp RLE top-down negative height paths" {
  let rle8 = bmp_build_rle(2, 1, 8, 1, [2, 1, 0, 0, 0, 1])
  let g8 = match @qr.decode_bmp_gray(bmp_neg_height(rle8, 1)) {
    Some(g) => g
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(g8[0][0] == 255)
  assert_true(g8[0][1] == 255)
  let rle8a = bmp_build_rle(4, 1, 8, 1, [0, 3, 1, 0, 1, 0, 1, 0, 0, 0, 0, 1])
  assert_true(@qr.decode_bmp_gray(bmp_neg_height(rle8a, 1)) is Some(_))
  let rle4a = bmp_build_rle(6, 1, 4, 2, [
    0, 5, 0x10, 0x00, 0x10, 0, 1, 0x10, 0, 0, 0, 1,
  ])
  assert_true(@qr.decode_bmp_gray(bmp_neg_height(rle4a, 1)) is Some(_))
}
