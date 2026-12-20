/// Real-world image robustness tests (blackbox, @qr.pub only):
///   - fractional pixel scale + pixel shift (non-integer screenshot scaling)
///   - diagonal corner shadow (uneven illumination via adaptive retry)
///   - light 3x3 blur (compression / defocus), with a broken-finder control
///   - tight quiet zone (0 / 1 module) behavior lock
///   - inverted polarity (light-on-dark) behavior lock
///   - PNG color types 0/2/4/6 + bit depth 1/16, palette(3), Adam7 interlaced
///   - PNG ancillary chunk (tEXt) and split IDAT stream
///   - corrupted IDAT payload mutation control
///
/// Helpers reuse img_* from image_decode_test.mbt (same blackbox package).

///|
/// CRC-32 (same polynomial as PNG / the implementation under test).
fn ire_crc32(data : Array[Int32]) -> Int32 {
  let mut crc : Int32 = 0xFFFFFFFF
  for v in data {
    crc = crc ^ (v & 0xFF)
    for _j = 0; _j < 8; _j = _j + 1 {
      if (crc & 1) != 0 {
        crc = ((crc >> 1) & 0x7FFFFFFF) ^ 0xEDB88320
      } else {
        crc = (crc >> 1) & 0x7FFFFFFF
      }
    }
  }
  (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF
}

///|
/// Adler-32 checksum (zlib convention).
fn ire_adler32(data : Array[Int32]) -> Int32 {
  let mut a = 1
  let mut b = 0
  for v in data {
    a = (a + (v & 0xFF)) % 65521
    b = (b + a) % 65521
  }
  (b << 16) | a
}

///|
fn ire_push_be32(out : Array[Int32], v : Int32) -> Unit {
  out.push((v >> 24) & 0xFF)
  out.push((v >> 16) & 0xFF)
  out.push((v >> 8) & 0xFF)
  out.push(v & 0xFF)
}

///|
/// Append one PNG chunk (length + type + data + CRC over type+data).
fn ire_append_chunk(
  out : Array[Int32],
  kind : String,
  data : Array[Int32],
) -> Unit {
  ire_push_be32(out, data.length())
  let crc_in : Array[Int32] = []
  for c in kind.iter() {
    let b = c.to_int()
    out.push(b)
    crc_in.push(b)
  }
  for v in data {
    out.push(v & 0xFF)
    crc_in.push(v & 0xFF)
  }
  ire_push_be32(out, ire_crc32(crc_in))
}

///|
/// Wrap raw scanline bytes in a valid zlib stream using deflate stored blocks
/// (splits into <= 65535-byte blocks when needed).
fn ire_zlib_stored(raw : Array[Int32]) -> Array[Int32] {
  let out : Array[Int32] = [0x78, 0x01]
  let total = raw.length()
  let mut off = 0
  if total == 0 {
    out.push(0x01)
    out.push(0)
    out.push(0)
    out.push(0xFF)
    out.push(0xFF)
  }
  while off < total {
    let n = if total - off > 65535 { 65535 } else { total - off }
    let last = off + n >= total
    out.push(if last { 0x01 } else { 0x00 })
    out.push(n & 0xFF)
    out.push((n >> 8) & 0xFF)
    let nlen = (n ^ 0xFFFF) & 0xFFFF
    out.push(nlen & 0xFF)
    out.push((nlen >> 8) & 0xFF)
    for i = 0; i < n; i = i + 1 {
      out.push(raw[off + i] & 0xFF)
    }
    off = off + n
  }
  ire_push_be32(out, ire_adler32(raw))
  out
}

///|
/// Build a syntactically valid PNG from a grayscale bitmap for a given
/// color type (0=gray, 2=RGB, 3=palette, 4=gray+alpha, 6=RGBA),
/// bit depth (packed for gray/palette 1/2/4), interlace flag, optional tEXt
/// chunk and optional split across two IDAT chunks. Valid chunk CRCs.
fn ire_build_png(
  gray : FixedArray[FixedArray[Int32]],
  color_type : Int32,
  bit_depth : Int32,
  interlace : Int32,
  add_text : Bool,
  split_idat : Bool,
) -> FixedArray[Int32] {
  let height = gray.length()
  let width = gray[0].length()
  let raw : Array[Int32] = []
  for y = 0; y < height; y = y + 1 {
    raw.push(0) // filter type None
    if color_type == 0 && bit_depth < 8 {
      let maxv = (1 << bit_depth) - 1
      let mut bit = 0
      let mut byte_val = 0
      for x = 0; x < width; x = x + 1 {
        let sample = if gray[y][x] >= 128 { maxv } else { 0 }
        byte_val = (byte_val << bit_depth) | sample
        bit += bit_depth
        if bit == 8 {
          raw.push(byte_val & 0xFF)
          byte_val = 0
          bit = 0
        }
      }
      if bit > 0 {
        byte_val = byte_val << (8 - bit)
        raw.push(byte_val & 0xFF)
      }
    } else if color_type == 0 {
      for x = 0; x < width; x = x + 1 {
        raw.push(gray[y][x] & 0xFF)
      }
    } else if color_type == 2 {
      // RGB with a warm tint on dark pixels and a cool tint on light
      // pixels, so the luma path is truly exercised (not just v,v,v).
      for x = 0; x < width; x = x + 1 {
        let v = gray[y][x]
        if v < 128 {
          raw.push(if v + 10 > 255 { 255 } else { v + 10 })
          raw.push(v)
          raw.push(if v + 5 > 255 { 255 } else { v + 5 })
        } else {
          raw.push(v)
          raw.push(if v > 250 { 245 } else { v })
          raw.push(if v > 245 { 235 } else { v })
        }
      }
    } else if color_type == 3 && bit_depth < 8 {
      let mut bit = 0
      let mut byte_val = 0
      for x = 0; x < width; x = x + 1 {
        let sample = if gray[y][x] >= 128 { 1 } else { 0 }
        byte_val = (byte_val << bit_depth) | sample
        bit += bit_depth
        if bit == 8 {
          raw.push(byte_val & 0xFF)
          byte_val = 0
          bit = 0
        }
      }
      if bit > 0 {
        byte_val = byte_val << (8 - bit)
        raw.push(byte_val & 0xFF)
      }
    } else if color_type == 3 {
      for x = 0; x < width; x = x + 1 {
        raw.push(if gray[y][x] < 128 { 0 } else { 1 })
      }
    } else if color_type == 4 {
      for x = 0; x < width; x = x + 1 {
        raw.push(gray[y][x] & 0xFF)
        raw.push(255)
      }
    } else if color_type == 6 {
      for x = 0; x < width; x = x + 1 {
        let v = gray[y][x]
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(255)
      }
    }
  }
  let out : Array[Int32] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  let ihdr : Array[Int32] = []
  ire_push_be32(ihdr, width)
  ire_push_be32(ihdr, height)
  ihdr.push(bit_depth & 0xFF)
  ihdr.push(color_type & 0xFF)
  ihdr.push(0) // compression method
  ihdr.push(0) // filter method
  ihdr.push(interlace & 0xFF)
  ire_append_chunk(out, "IHDR", ihdr)
  if color_type == 3 {
    ire_append_chunk(out, "PLTE", [0, 0, 0, 255, 255, 255])
  }
  if add_text {
    let text : Array[Int32] = []
    for c in "Comment".iter() {
      text.push(c.to_int())
    }
    text.push(0)
    for c in "ir-test".iter() {
      text.push(c.to_int())
    }
    ire_append_chunk(out, "tEXt", text)
  }
  let z = ire_zlib_stored(raw)
  if split_idat && z.length() > 4 {
    let mid = z.length() / 2
    let first : Array[Int32] = []
    let second : Array[Int32] = []
    for i = 0; i < z.length(); i = i + 1 {
      if i < mid {
        first.push(z[i])
      } else {
        second.push(z[i])
      }
    }
    ire_append_chunk(out, "IDAT", first)
    ire_append_chunk(out, "IDAT", second)
  } else {
    ire_append_chunk(out, "IDAT", z)
  }
  ire_append_chunk(out, "IEND", [])
  FixedArray::from_array(out)
}

///|
/// Render a module matrix at a fractional pixels-per-module scale, with a
/// pixel offset (dx, dy) into a larger canvas. Nearest-neighbor sampling.
fn ire_render_frac(
  m : FixedArray[FixedArray[Int32]],
  scale : Double,
  quiet : Int32,
  dx : Int32,
  dy : Int32,
  dark : Int32,
  light : Int32,
) -> FixedArray[FixedArray[Int32]] {
  let size = m.length()
  let total = size + quiet * 2
  let content = (total.to_double() * scale).ceil().to_int()
  let dim_x = content + dx
  let dim_y = content + dy
  let out : FixedArray[FixedArray[Int32]] = FixedArray::make(
    dim_y,
    FixedArray::make(dim_x, light),
  )
  for y = 0; y < dim_y; y = y + 1 {
    out[y] = FixedArray::make(dim_x, light)
    let sy = y - dy
    if sy >= 0 {
      let my = (sy.to_double() / scale).floor().to_int() - quiet
      for x = 0; x < dim_x; x = x + 1 {
        let sx = x - dx
        if sx >= 0 {
          let mx = (sx.to_double() / scale).floor().to_int() - quiet
          if mx >= 0 && mx < size && my >= 0 && my < size && m[my][mx] == 1 {
            out[y][x] = dark
          }
        }
      }
    }
  }
  out
}

///|
/// Diagonal corner shadow: light ramps from full at top-left to
/// (1 - strength) at bottom-right.
fn ire_diagonal_shadow(
  g : FixedArray[FixedArray[Int32]],
  strength : Double,
) -> FixedArray[FixedArray[Int32]] {
  let h = g.length()
  let w = g[0].length()
  let out : FixedArray[FixedArray[Int32]] = FixedArray::make(
    h,
    FixedArray::make(w, 0),
  )
  let denom = (w + h - 2).to_double()
  for y = 0; y < h; y = y + 1 {
    out[y] = FixedArray::make(w, 0)
    for x = 0; x < w; x = x + 1 {
      let t = (x + y).to_double() / denom
      let level = 1.0 - strength * t
      let v = (g[y][x].to_double() * level).to_int()
      out[y][x] = if v < 0 { 0 } else if v > 255 { 255 } else { v }
    }
  }
  out
}

///|
/// 3x3 box blur (mean of up to 9 neighbors), values stay in 0..255.
fn ire_box_blur(
  g : FixedArray[FixedArray[Int32]],
) -> FixedArray[FixedArray[Int32]] {
  let h = g.length()
  let w = g[0].length()
  let out : FixedArray[FixedArray[Int32]] = FixedArray::make(
    h,
    FixedArray::make(w, 0),
  )
  for y = 0; y < h; y = y + 1 {
    out[y] = FixedArray::make(w, 0)
    for x = 0; x < w; x = x + 1 {
      let mut sum = 0
      let mut cnt = 0
      for dy = -1; dy <= 1; dy = dy + 1 {
        let yy = y + dy
        if yy >= 0 && yy < h {
          for dx = -1; dx <= 1; dx = dx + 1 {
            let xx = x + dx
            if xx >= 0 && xx < w {
              sum += g[yy][xx]
              cnt += 1
            }
          }
        }
      }
      out[y][x] = sum / cnt
    }
  }
  out
}

///|
/// Decode PNG bytes -> gray -> payload through the full image entry.
fn ire_png_roundtrip_payload(
  png : FixedArray[Int32],
  data : FixedArray[Int32],
  label : String,
) -> Unit {
  let bytes = @qr.bytes_of_i32(png)
  let gray = match @qr.decode_image_gray(bytes) {
    Some(g) => g
    None => abort("image robustness \{label}: decode_image_gray returned None")
  }
  let decoded = @qr.decode_from_pixels(gray)
  img_assert_payload_eq(decoded, data, label)
}

///|
/// Small V1 QR grayscale bitmap rendered at scale 4 quiet 4 (116x116):
/// keeps PNG stored-block sizes comfortably below 64 KiB for RGBA.
fn ire_small_qr_gray(data : FixedArray[Int32]) -> FixedArray[FixedArray[Int32]] {
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  img_render_gray(img_qr_to_matrix(qr), 4, 4, 0, 255)
}

///|
test "image robustness: fractional scale 7.3 with pixel shift" {
  let data = img_random(20, 731)
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 2)
  let gray = ire_render_frac(img_qr_to_matrix(qr), 7.3, 4, 2, 3, 0, 255)
  let decoded = @qr.decode_from_pixels(gray)
  img_assert_payload_eq(decoded, data, "frac 7.3 shift 2,3")
}

///|
test "image robustness: fractional scale 6.4 version 3" {
  let data = img_random(30, 640)
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 3)
  let gray = ire_render_frac(img_qr_to_matrix(qr), 6.4, 4, 1, 2, 0, 255)
  let decoded = @qr.decode_from_pixels(gray)
  img_assert_payload_eq(decoded, data, "frac 6.4 v3")
}

///|
test "image robustness: diagonal corner shadow decodes" {
  let data = img_random(30, 314)
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 2)
  let base = img_render_gray(img_qr_to_matrix(qr), 8, 4, 0, 255)
  let lit = ire_diagonal_shadow(base, 0.72)
  let h = lit.length()
  // Sanity: the lighting ramp really darkened the far corner.
  assert_true(lit[0][0] == 255)
  assert_true(lit[h - 1][h - 1] < 150)
  let decoded = @qr.decode_from_pixels(lit)
  img_assert_payload_eq(decoded, data, "diagonal shadow")
}

///|
test "image robustness: light 3x3 blur decodes" {
  let data = img_random(20, 111)
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 2)
  let base = img_render_gray(img_qr_to_matrix(qr), 8, 4, 0, 255)
  let blurred = ire_box_blur(base)
  let decoded = @qr.decode_from_pixels(blurred)
  img_assert_payload_eq(decoded, data, "light blur")
}

///|
/// Mutation control: erase the top-left finder pattern of a blurred
/// image. Three finder candidates are required for localization, so the
/// decode gate must turn red (None) — proves the blur assertion is not
/// trivially accepting any image.
test "image robustness: erased finder on blurred image fails decode" {
  let data = img_random(20, 111)
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 2)
  let base = img_render_gray(img_qr_to_matrix(qr), 8, 4, 0, 255)
  let blurred = ire_box_blur(base)
  // Sanity: the unmutated blurred image decodes.
  assert_true(@qr.decode_from_pixels(blurred) is Some(_))
  let h = blurred.length()
  let quiet_px = 4 * 8
  let finder_end = quiet_px + 7 * 8 + 8
  for y = quiet_px; y < h && y < finder_end; y = y + 1 {
    for x = quiet_px; x < blurred[y].length() && x < finder_end; x = x + 1 {
      blurred[y][x] = 255
    }
  }
  assert_true(@qr.decode_from_pixels(blurred) is None)
}

///|
test "image robustness: quiet zone 1 decodes" {
  let data = img_bytes([21, 22, 23, 24])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let gray = img_render_gray(img_qr_to_matrix(qr), 8, 1, 0, 255)
  let decoded = @qr.decode_from_pixels(gray)
  img_assert_payload_eq(decoded, data, "quiet 1")
}

///|
/// Behavior lock: a QR rendered with zero quiet zone touches the image
/// edge. Locked behavior: the finder scan still localizes it (windows of
/// five runs starting at the edge), so it currently decodes correctly.
/// If this ever changes to None the lock must be revisited deliberately.
test "image robustness: zero quiet zone behavior lock" {
  let data = img_bytes([31, 32, 33, 34])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let gray = img_render_gray(img_qr_to_matrix(qr), 8, 0, 0, 255)
  let decoded = @qr.decode_from_pixels(gray)
  img_assert_payload_eq(decoded, data, "zero quiet")
}

///|
/// Inverted polarity (white modules on a black canvas): the decoder retries
/// with the binarized bitmap flipped, so dark-background QR screenshots
/// decode to the exact original payload.
test "image robustness: inverted polarity decodes" {
  let data = img_bytes([41, 42, 43, 44])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let normal = img_render_gray(img_qr_to_matrix(qr), 8, 4, 0, 255)
  // Sanity: normal polarity still decodes (no regression).
  assert_true(@qr.decode_from_pixels(normal) is Some(_))
  let inverted = img_render_gray(img_qr_to_matrix(qr), 8, 4, 255, 0)
  let decoded = @qr.decode_from_pixels(inverted)
  img_assert_payload_eq(decoded, data, "inverted")
}

///|
test "image robustness: inverted with noise and corner shadow decodes" {
  let data = img_random(20, 4242)
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 2)
  let base = img_render_gray(img_qr_to_matrix(qr), 8, 4, 255, 0)
  let shadowed = ire_diagonal_shadow(base, 0.35)
  let noisy = img_add_noise(shadowed, 25, 555)
  let decoded = @qr.decode_from_pixels(noisy)
  img_assert_payload_eq(decoded, data, "inverted noise+shadow")
}

///|
/// Mutation control: erase the top-left finder on an inverted image by
/// painting it background-black. Only two finders remain, so localization
/// must fail even with the inverted-polarity retry.
test "image robustness: inverted erased finder fails decode (mutation control)" {
  let data = img_bytes([45, 46, 47, 48])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let inv = img_render_gray(img_qr_to_matrix(qr), 8, 4, 255, 0)
  // Sanity: the intact inverted image decodes.
  assert_true(@qr.decode_from_pixels(inv) is Some(_))
  let quiet_px = 4 * 8
  let finder_end = quiet_px + 7 * 8 + 8
  let h = inv.length()
  for y = quiet_px; y < h && y < finder_end; y = y + 1 {
    for x = quiet_px; x < inv[y].length() && x < finder_end; x = x + 1 {
      inv[y][x] = 0
    }
  }
  assert_true(@qr.decode_from_pixels(inv) is None)
}

///|
/// Inverted QR carried through a real PNG (gray8) round-trips through
/// decode_image_gray -> decode_from_pixels.
test "image robustness: inverted png gray8 decodes" {
  let data = img_bytes([49, 50, 51, 52])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let gray = img_render_gray(img_qr_to_matrix(qr), 4, 4, 255, 0)
  let png = ire_build_png(gray, 0, 8, 0, false, false)
  ire_png_roundtrip_payload(png, data, "inverted png gray8")
}

///|
test "image robustness: png color type 0 gray8 decodes" {
  let data = img_bytes([51, 52, 53, 54])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 0, 8, 0, false, false)
  ire_png_roundtrip_payload(png, data, "png gray8")
}

///|
test "image robustness: png color type 0 gray1 decodes" {
  let data = img_bytes([55, 56, 57, 58])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 0, 1, 0, false, false)
  ire_png_roundtrip_payload(png, data, "png gray1")
}

///|
test "image robustness: png color type 2 rgb decodes" {
  let data = img_bytes([61, 62, 63, 64])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 2, 8, 0, false, false)
  ire_png_roundtrip_payload(png, data, "png rgb")
}

///|
test "image robustness: png color type 6 rgba decodes" {
  let data = img_bytes([65, 66, 67, 68])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 6, 8, 0, false, false)
  ire_png_roundtrip_payload(png, data, "png rgba")
}

///|
test "image robustness: png color type 4 gray+alpha decodes" {
  let data = img_bytes([71, 72, 73, 74])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 4, 8, 0, false, false)
  ire_png_roundtrip_payload(png, data, "png gray+alpha")
}

///|
test "image robustness: png palette color type 3 decodes" {
  let data = img_bytes([75, 76, 77, 78])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 3, 8, 0, false, false)
  ire_png_roundtrip_payload(png, data, "png palette")
}

///|
test "image robustness: png interlaced gray8 decodes" {
  let data = img_bytes([81, 82, 83, 84])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png_interlaced(gray, 0)
  ire_png_roundtrip_payload(png, data, "png interlaced gray8")
}

///|
test "image robustness: png interlaced rgba decodes" {
  let data = img_bytes([81, 82, 83, 84])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png_interlaced(gray, 6)
  ire_png_roundtrip_payload(png, data, "png interlaced rgba")
}

///|
test "image robustness: png with tEXt chunk decodes" {
  let data = img_bytes([85, 86, 87, 88])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 0, 8, 0, true, false)
  ire_png_roundtrip_payload(png, data, "png tEXt")
}

///|
test "image robustness: png split across two IDAT chunks decodes" {
  let data = img_bytes([91, 92, 93, 94])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 0, 8, 0, false, true)
  ire_png_roundtrip_payload(png, data, "png split IDAT")
}

///|
/// Mutation control: flip one byte inside the IDAT zlib payload (Adler-32
/// / pixel corruption). The decoder must not claim success with a wrong
/// payload: either it returns None or the pixels no longer decode back to
/// the original data.
test "image robustness: corrupted IDAT payload rejected (mutation control)" {
  let data = img_bytes([95, 96, 97, 98])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 0, 8, 0, false, false)
  // Layout: 8 sig + 25 IHDR + 4 len + 4 type -> IDAT data starts at 41.
  assert_true(
    png[37] == 0x49 && png[38] == 0x44 && png[39] == 0x41 && png[40] == 0x54,
  )
  png[45] = (png[45] ^ 0xFF) & 0xFF
  let bytes = @qr.bytes_of_i32(png)
  match @qr.decode_image_gray(bytes) {
    None => assert_true(true)
    Some(g) =>
      match @qr.decode_from_pixels(g) {
        None => assert_true(true)
        Some(d) => {
          // If a payload ever comes back, it must not silently match.
          let mut same = d.length() == data.length()
          if same {
            for i = 0; i < data.length(); i = i + 1 {
              if d[i] != data[i] {
                same = false
              }
            }
          }
          assert_true(!same)
        }
      }
  }
}

///|
/// Assemble scanline bytes into a complete PNG with valid chunk CRCs.
fn ire_assemble_png(
  raw : Array[Int32],
  width : Int32,
  height : Int32,
  color_type : Int32,
  bit_depth : Int32,
  interlace : Int32,
) -> FixedArray[Int32] {
  let out : Array[Int32] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  let ihdr : Array[Int32] = []
  ire_push_be32(ihdr, width)
  ire_push_be32(ihdr, height)
  ihdr.push(bit_depth & 0xFF)
  ihdr.push(color_type & 0xFF)
  ihdr.push(0)
  ihdr.push(0)
  ihdr.push(interlace & 0xFF)
  ire_append_chunk(out, "IHDR", ihdr)
  ire_append_chunk(out, "IDAT", ire_zlib_stored(raw))
  ire_append_chunk(out, "IEND", [])
  FixedArray::from_array(out)
}

///|
/// Build a 16-bit PNG (high byte = low byte = gray value) for color
/// types 0 (gray), 2 (RGB) and 6 (RGBA).
fn ire_build_png_16(
  gray : FixedArray[FixedArray[Int32]],
  color_type : Int32,
) -> FixedArray[Int32] {
  let height = gray.length()
  let width = gray[0].length()
  let raw : Array[Int32] = []
  for y = 0; y < height; y = y + 1 {
    raw.push(0)
    for x = 0; x < width; x = x + 1 {
      let v = gray[y][x] & 0xFF
      if color_type == 0 {
        raw.push(v)
        raw.push(v)
      } else if color_type == 2 {
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(v)
      } else {
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(v)
        raw.push(255)
        raw.push(255)
      }
    }
  }
  ire_assemble_png(raw, width, height, color_type, 16, 0)
}

///|
/// Build an Adam7-interlaced PNG for gray8 (type 0), RGB (2) or RGBA (6).
fn ire_build_png_interlaced(
  gray : FixedArray[FixedArray[Int32]],
  color_type : Int32,
) -> FixedArray[Int32] {
  let height = gray.length()
  let width = gray[0].length()
  let xs = [0, 4, 0, 2, 0, 1, 0]
  let ys = [0, 0, 4, 0, 2, 0, 1]
  let dxs = [8, 8, 4, 4, 2, 2, 1]
  let dys = [8, 8, 8, 4, 4, 2, 2]
  let raw : Array[Int32] = []
  for p = 0; p < 7; p = p + 1 {
    let x0 = xs[p]
    let y0 = ys[p]
    let dx = dxs[p]
    let dy = dys[p]
    let pw = if width <= x0 { 0 } else { (width - x0 + dx - 1) / dx }
    let ph = if height <= y0 { 0 } else { (height - y0 + dy - 1) / dy }
    if pw == 0 || ph == 0 {
      continue
    }
    for py = 0; py < ph; py = py + 1 {
      let iy = y0 + py * dy
      raw.push(0)
      for px = 0; px < pw; px = px + 1 {
        let ix = x0 + px * dx
        let v = gray[iy][ix] & 0xFF
        if color_type == 0 {
          raw.push(v)
        } else if color_type == 2 {
          raw.push(v)
          raw.push(v)
          raw.push(v)
        } else {
          raw.push(v)
          raw.push(v)
          raw.push(v)
          raw.push(255)
        }
      }
    }
  }
  ire_assemble_png(raw, width, height, color_type, 8, 1)
}

///|
test "image robustness: png 16-bit gray decodes" {
  let data = img_bytes([101, 102, 103, 104])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png_16(gray, 0)
  ire_png_roundtrip_payload(png, data, "png 16-bit gray")
}

///|
test "image robustness: png 16-bit rgb decodes" {
  let data = img_bytes([105, 106, 107, 108])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png_16(gray, 2)
  ire_png_roundtrip_payload(png, data, "png 16-bit rgb")
}

///|
test "image robustness: png 16-bit rgba decodes" {
  let data = img_bytes([109, 110, 111, 112])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png_16(gray, 6)
  ire_png_roundtrip_payload(png, data, "png 16-bit rgba")
}

///|
/// Mutation control: flip a byte in the IHDR without fixing its CRC.
/// CRC validation must reject the chunk before using its fields.
test "image robustness: png bad chunk CRC rejected (mutation control)" {
  let data = img_bytes([113, 114, 115, 116])
  let gray = ire_small_qr_gray(data)
  let png = ire_build_png(gray, 0, 8, 0, false, false)
  // Byte 16 is the high byte of IHDR width; flipping it invalidates the
  // IHDR CRC (which covers type + data).
  png[16] = (png[16] ^ 0xFF) & 0xFF
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(png)) is None)
}

///|
/// Paeth predictor (mirrors the PNG spec) for the test-side filter encoder.
fn ire_paeth(a : Int32, b : Int32, c : Int32) -> Int32 {
  let p = a + b - c
  let pa = if p > a { p - a } else { a - p }
  let pb = if p > b { p - b } else { b - p }
  let pc = if p > c { p - c } else { c - p }
  if pa <= pb && pa <= pc {
    a
  } else if pb <= pc {
    b
  } else {
    c
  }
}

///|
/// Build a gray8 PNG whose scanlines use the given PNG filter type
/// (0=None, 1=Sub, 2=Up, 3=Average, 4=Paeth).
fn ire_build_png_filtered(
  gray : FixedArray[FixedArray[Int32]],
  filter_type : Int32,
) -> FixedArray[Int32] {
  let height = gray.length()
  let width = gray[0].length()
  let raw : Array[Int32] = []
  let prev : FixedArray[Int32] = FixedArray::make(width, 0)
  for y = 0; y < height; y = y + 1 {
    raw.push(filter_type)
    let cur : FixedArray[Int32] = FixedArray::make(width, 0)
    for x = 0; x < width; x = x + 1 {
      let v = gray[y][x] & 0xFF
      cur[x] = v
      let a = if x > 0 { gray[y][x - 1] & 0xFF } else { 0 }
      let b = prev[x]
      let c = if x > 0 { prev[x - 1] } else { 0 }
      let pred = if filter_type == 1 {
        a
      } else if filter_type == 2 {
        b
      } else if filter_type == 3 {
        (a + b) / 2
      } else {
        ire_paeth(a, b, c)
      }
      raw.push((v - pred) & 0xFF)
    }
    for x = 0; x < width; x = x + 1 {
      prev[x] = cur[x]
    }
  }
  ire_assemble_png(raw, width, height, 0, 8, 0)
}

///|
/// Recompute the CRC of the chunk starting at `pos` in-place.
fn ire_fix_chunk_crc(png : FixedArray[Int32], pos : Int32) -> Unit {
  let len = (png[pos] << 24) |
    (png[pos + 1] << 16) |
    (png[pos + 2] << 8) |
    png[pos + 3]
  let crc_in : Array[Int32] = []
  for i = 0; i < 4 + len; i = i + 1 {
    crc_in.push(png[pos + 4 + i] & 0xFF)
  }
  let crc = ire_crc32(crc_in)
  let cpos = pos + 8 + len
  png[cpos] = (crc >> 24) & 0xFF
  png[cpos + 1] = (crc >> 16) & 0xFF
  png[cpos + 2] = (crc >> 8) & 0xFF
  png[cpos + 3] = crc & 0xFF
}

///|
/// Locate the start of a chunk with the given 4-char type; -1 if absent.
fn ire_find_chunk(png : FixedArray[Int32], kind : String) -> Int32 {
  let chars = kind.to_array()
  let mut pos = 8
  while pos + 12 <= png.length() {
    let len = (png[pos] << 24) |
      (png[pos + 1] << 16) |
      (png[pos + 2] << 8) |
      png[pos + 3]
    let t0 = png[pos + 4]
    let t1 = png[pos + 5]
    let t2 = png[pos + 6]
    let t3 = png[pos + 7]
    if t0 == chars[0].to_int() &&
      t1 == chars[1].to_int() &&
      t2 == chars[2].to_int() &&
      t3 == chars[3].to_int() {
      return pos
    }
    pos = pos + 12 + len
  }
  -1
}

///|
test "image robustness: png filter types 1-4 roundtrip" {
  let data = img_bytes([117, 118, 119, 120])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let gray = img_render_gray(img_qr_to_matrix(qr), 4, 4, 0, 255)
  for ft in [1, 2, 3, 4] {
    let png = ire_build_png_filtered(gray, ft)
    ire_png_roundtrip_payload(png, data, "png filter \{ft}")
  }
}

///|
test "image robustness: png gray 2-bit and 4-bit decode" {
  let data = img_bytes([121, 122, 123, 124])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let gray = img_render_gray(img_qr_to_matrix(qr), 4, 4, 0, 255)
  let png2 = ire_build_png(gray, 0, 2, 0, false, false)
  ire_png_roundtrip_payload(png2, data, "png gray2")
  let png4 = ire_build_png(gray, 0, 4, 0, false, false)
  ire_png_roundtrip_payload(png4, data, "png gray4")
}

///|
test "image robustness: png palette 1/2/4-bit decode" {
  let data = img_bytes([125, 126, 127, 128])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let gray = img_render_gray(img_qr_to_matrix(qr), 4, 4, 0, 255)
  for bd in [1, 2, 4] {
    let png = ire_build_png(gray, 3, bd, 0, false, false)
    ire_png_roundtrip_payload(png, data, "png palette bd \{bd}")
  }
}

///|
/// Mutation controls for malformed PNG structure: invalid IHDR length,
/// missing palette, invalid palette index, invalid interlace, invalid
/// color type / bit depth, invalid filter type, truncated scanlines,
/// bad chunk length, empty IDAT.
test "image robustness: png malformed inputs rejected (mutation controls)" {
  let data = img_bytes([131, 132])
  let qr = @qr.encode_binary(data, @qr.ecc_low(), 1)
  let gray = img_render_gray(img_qr_to_matrix(qr), 4, 4, 0, 255)
  // 1) Bad IHDR length (12 bytes) with a valid CRC -> rejected.
  let bad_ihdr = ire_assemble_png([0, 0], 1, 1, 0, 8, 0)
  let ihdr_pos = ire_find_chunk(bad_ihdr, "IHDR")
  assert_true(ihdr_pos == 8)
  // Rebuild a tiny PNG with an IHDR chunk carrying 12 data bytes.
  let out : Array[Int32] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  ire_append_chunk(out, "IHDR", [0, 0, 0, 1, 0, 0, 0, 1, 8, 0, 0, 0])
  ire_append_chunk(out, "IDAT", ire_zlib_stored([0, 0]))
  ire_append_chunk(out, "IEND", [])
  assert_true(
    @qr.decode_image_gray(@qr.bytes_of_i32(FixedArray::from_array(out))) is None,
  )
  // 2) Invalid chunk length (claims more bytes than available).
  let malformed = ire_build_png(gray, 0, 8, 0, false, false)
  malformed[11] = 200
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(malformed)) is None)
  // 3) Missing PLTE for color type 3.
  let no_plte = ire_assemble_png([0, 1, 0, 1], 2, 2, 3, 8, 0)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(no_plte)) is None)
  // 4) Invalid palette index (PLTE has 2 entries, pixel index 5).
  let pal_png = ire_build_png(gray, 3, 8, 0, false, false)
  let idat_pos = ire_find_chunk(pal_png, "IDAT")
  assert_true(idat_pos > 0)
  let raw_off = idat_pos + 8 + 7
  pal_png[raw_off + 1] = 5
  ire_fix_chunk_crc(pal_png, idat_pos)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(pal_png)) is None)
  // 5) Invalid interlace value 2.
  let bad_interlace = ire_assemble_png([0, 0], 1, 1, 0, 8, 2)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(bad_interlace)) is None)
  // 6) Invalid color type 7 and invalid depth combo (RGB depth 4).
  let bad_type = ire_assemble_png([0, 0], 1, 1, 7, 8, 0)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(bad_type)) is None)
  let bad_depth = ire_assemble_png([0, 0], 1, 1, 2, 4, 0)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(bad_depth)) is None)
  // 7) Invalid filter type 5.
  let bad_filter = ire_assemble_png([5, 0], 1, 1, 0, 8, 0)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(bad_filter)) is None)
  // 8) Truncated scanline data (1 byte for 1x1 gray8 needs 2).
  let short_raw = ire_assemble_png([0], 1, 1, 0, 8, 0)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(short_raw)) is None)
  // 9) Empty IDAT (IHDR + IEND only).
  let empty_out : Array[Int32] = [
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  ]
  let ihdr2 : Array[Int32] = []
  ire_push_be32(ihdr2, 1)
  ire_push_be32(ihdr2, 1)
  ihdr2.push(8)
  ihdr2.push(0)
  ihdr2.push(0)
  ihdr2.push(0)
  ihdr2.push(0)
  ire_append_chunk(empty_out, "IHDR", ihdr2)
  ire_append_chunk(empty_out, "IEND", [])
  assert_true(
    @qr.decode_image_gray(@qr.bytes_of_i32(FixedArray::from_array(empty_out)))
    is None,
  )
  // 10) Zero width.
  let zero_w = ire_assemble_png([], 0, 1, 0, 8, 0)
  assert_true(@qr.decode_image_gray(@qr.bytes_of_i32(zero_w)) is None)
}
