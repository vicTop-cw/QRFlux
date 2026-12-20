/// PNG decoder: byte stream -> grayscale bitmap.
/// This closes the loop with image.mbt's to_png: a PNG file written by
/// QRFlux (or any standard PNG screenshot) can be read back into pixels
/// and fed to decode_from_pixels.
///
/// Chunk parsing (with CRC-32 validation), unfiltering, Adam7 de-interlacing
/// and bit-depth/color expansion are self-implemented; zlib decompression
/// reuses the MoonBit standard library (moonbitlang/core/compress/zlib).

///|
/// Read a big-endian u32 from a byte view at offset.
fn png_u32(data : BytesView, off : Int32) -> Int32 {
  ((data[off].to_int() & 0xFF) << 24) |
  ((data[off + 1].to_int() & 0xFF) << 16) |
  ((data[off + 2].to_int() & 0xFF) << 8) |
  (data[off + 3].to_int() & 0xFF)
}

///|
/// PNG Paeth predictor (filter type 4).
fn png_paeth(a : Int32, b : Int32, c : Int32) -> Int32 {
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
/// Helper: pack a FixedArray[Int32] (each 0..255) into Bytes.
pub fn bytes_of_i32(data : FixedArray[Int32]) -> Bytes {
  let buf = Buffer()
  for i = 0; i < data.length(); i = i + 1 {
    buf.write_byte((data[i] & 0xFF).to_byte())
  }
  buf.to_bytes()
}

///|
/// Unified image entry: sniff the magic bytes and dispatch to the
/// self-implemented decoder for that format (currently PNG and BMP).
/// Returns None for unsupported or corrupt input.
pub fn decode_image_gray(data : Bytes) -> FixedArray[FixedArray[Int32]]? {
  let n = data.length()
  if n >= 8 &&
    data[0].to_int() == 0x89 &&
    data[1].to_int() == 0x50 &&
    data[2].to_int() == 0x4E &&
    data[3].to_int() == 0x47 {
    return decode_png_gray(data)
  }
  if n >= 2 && data[0].to_int() == 0x42 && data[1].to_int() == 0x4D {
    return decode_bmp_gray(data)
  }
  None
}

///|
/// Decode a PNG into a grayscale bitmap (0..255).
/// Supported color types: 0 (gray, bit depth 1/2/4/8/16), 2 (RGB 8/16-bit),
/// 3 (palette, bit depth 1/2/4/8 with PLTE), 4 (gray+alpha 8/16-bit),
/// 6 (RGBA 8/16-bit); non-interlaced and Adam7 interlaced. Returns None for
/// unsupported or corrupt input (bad signature, bad chunk CRC, bad depth,
/// truncated data, ...).
pub fn decode_png_gray(png : BytesView) -> FixedArray[FixedArray[Int32]]? {
  let n = png.length()
  if n < 8 + 25 {
    return None
  }
  // Signature: 89 50 4E 47 0D 0A 1A 0A
  let sig = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
  for i = 0; i < 8; i = i + 1 {
    if (png[i].to_int() & 0xFF) != sig[i] {
      return None
    }
  }
  // Walk chunks, collecting IHDR fields and concatenated IDAT payload.
  let mut width = 0
  let mut height = 0
  let mut bit_depth = 0
  let mut color_type = 0
  let mut interlace = 0
  let idat = Buffer()
  let plte = Buffer()
  let crc_table = png_crc_lut()
  let mut seen_ihdr = false
  let mut pos = 8
  while pos + 12 <= n {
    let len = png_u32(png, pos)
    if len < 0 || pos + 12 + len > n {
      return None
    }
    let t0 = png[pos + 4].to_int() & 0xFF
    let t1 = png[pos + 5].to_int() & 0xFF
    let t2 = png[pos + 6].to_int() & 0xFF
    let t3 = png[pos + 7].to_int() & 0xFF
    let stored_crc = png_u32(png, pos + 8 + len)
    if png_check_crc32(crc_table, png, pos + 4, 4 + len) != stored_crc {
      return None
    }
    let data_off = pos + 8
    if t0 == 0x49 && t1 == 0x48 && t2 == 0x44 && t3 == 0x52 {
      // IHDR
      if len != 13 {
        return None
      }
      width = png_u32(png, data_off)
      height = png_u32(png, data_off + 4)
      bit_depth = png[data_off + 8].to_int() & 0xFF
      color_type = png[data_off + 9].to_int() & 0xFF
      interlace = png[data_off + 12].to_int() & 0xFF
      seen_ihdr = true
    } else if t0 == 0x50 && t1 == 0x4C && t2 == 0x54 && t3 == 0x45 {
      // PLTE (palette): RGB triples, 1..256 entries.
      if len == 0 || len > 768 || len % 3 != 0 {
        return None
      }
      for i = 0; i < len; i = i + 1 {
        plte.write_byte(png[data_off + i])
      }
    } else if t0 == 0x49 && t1 == 0x44 && t2 == 0x41 && t3 == 0x54 {
      // IDAT
      for i = 0; i < len; i = i + 1 {
        idat.write_byte(png[data_off + i])
      }
    } else if t0 == 0x49 && t1 == 0x45 && t2 == 0x4E && t3 == 0x44 {
      // IEND
      break
    }
    pos = pos + 12 + len
  }
  if !seen_ihdr ||
    width <= 0 ||
    height <= 0 ||
    width > 65535 ||
    height > 65535 ||
    idat.length() == 0 {
    return None
  }
  if interlace != 0 && interlace != 1 {
    return None
  }
  let channels = match color_type {
    0 | 3 => 1
    2 => 3
    4 => 2
    6 => 4
    _ => return None
  }
  let depth_ok = if color_type == 0 {
    bit_depth == 1 ||
    bit_depth == 2 ||
    bit_depth == 4 ||
    bit_depth == 8 ||
    bit_depth == 16
  } else if color_type == 3 {
    bit_depth == 1 || bit_depth == 2 || bit_depth == 4 || bit_depth == 8
  } else {
    bit_depth == 8 || bit_depth == 16
  }
  if !depth_ok {
    return None
  }
  let plte_bytes = plte.to_bytes()
  if color_type == 3 && plte_bytes.length() < 3 {
    return None
  }
  // zlib-decompress the IDAT payload via the standard library.
  let zbytes = idat.to_bytes()
  let raw : Bytes = @zlib.decompress(zbytes) catch { _ => return None }
  // Output grayscale bitmap.
  let gray : FixedArray[FixedArray[Int32]] = FixedArray::make(
    height,
    FixedArray::make(width, 255),
  )
  for y = 0; y < height; y = y + 1 {
    gray[y] = FixedArray::make(width, 255)
  }
  let bits_per_pixel = channels * bit_depth
  let bpp = if bits_per_pixel / 8 < 1 { 1 } else { bits_per_pixel / 8 }
  let pass_x0 = [0, 4, 0, 2, 0, 1, 0]
  let pass_y0 = [0, 0, 4, 0, 2, 0, 1]
  let pass_dx = [8, 8, 4, 4, 2, 2, 1]
  let pass_dy = [8, 8, 8, 4, 4, 2, 2]
  let pass_count = if interlace == 0 { 1 } else { 7 }
  let mut rp = 0
  for pass = 0; pass < pass_count; pass = pass + 1 {
    let x0 = if interlace == 0 { 0 } else { pass_x0[pass] }
    let y0 = if interlace == 0 { 0 } else { pass_y0[pass] }
    let dx = if interlace == 0 { 1 } else { pass_dx[pass] }
    let dy = if interlace == 0 { 1 } else { pass_dy[pass] }
    let pass_w = if width <= x0 { 0 } else { (width - x0 + dx - 1) / dx }
    let pass_h = if height <= y0 { 0 } else { (height - y0 + dy - 1) / dy }
    if pass_w == 0 || pass_h == 0 {
      continue
    }
    let row_len = (pass_w * bits_per_pixel + 7) / 8
    if row_len <= 0 {
      return None
    }
    let prev : FixedArray[Int32] = FixedArray::make(row_len, 0)
    let cur : FixedArray[Int32] = FixedArray::make(row_len, 0)
    for py = 0; py < pass_h; py = py + 1 {
      if rp + 1 + row_len > raw.length() {
        return None
      }
      let ft = raw[rp].to_int() & 0xFF
      rp = rp + 1
      if ft > 4 {
        return None
      }
      for i = 0; i < row_len; i = i + 1 {
        let x = raw[rp + i].to_int() & 0xFF
        let a = if i >= bpp { cur[i - bpp] } else { 0 }
        let b = if py > 0 { prev[i] } else { 0 }
        let c = if py > 0 && i >= bpp { prev[i - bpp] } else { 0 }
        let v = match ft {
          0 => x
          1 => x + a
          2 => x + b
          3 => x + (a + b) / 2
          _ => x + png_paeth(a, b, c)
        }
        cur[i] = v & 0xFF
      }
      rp = rp + row_len
      let oy = y0 + py * dy
      if oy >= height {
        return None
      }
      if !png_convert_row(
          cur,
          gray[oy],
          pass_w,
          x0,
          dx,
          color_type,
          bit_depth,
          plte_bytes,
        ) {
        return None
      }
      for i = 0; i < row_len; i = i + 1 {
        prev[i] = cur[i]
      }
    }
  }
  Some(gray)
}

///|
/// CRC-32 lookup table (PNG/zlib polynomial 0xEDB88320).
fn png_crc_lut() -> FixedArray[Int32] {
  let t = FixedArray::make(256, 0)
  for i = 0; i < 256; i = i + 1 {
    let mut c = i
    for _j = 0; _j < 8; _j = _j + 1 {
      if (c & 1) != 0 {
        c = ((c >> 1) & 0x7FFFFFFF) ^ 0xEDB88320
      } else {
        c = (c >> 1) & 0x7FFFFFFF
      }
    }
    t[i] = c
  }
  t
}

///|
/// CRC-32 over data[start .. start + len).
fn png_check_crc32(
  table : FixedArray[Int32],
  data : BytesView,
  start : Int32,
  len : Int32,
) -> Int32 {
  let mut c : Int32 = 0xFFFFFFFF
  for i = 0; i < len; i = i + 1 {
    let b = data[start + i].to_int() & 0xFF
    c = table[(c ^ b) & 0xFF] ^ ((c >> 8) & 0x00FFFFFF)
  }
  c ^ 0xFFFFFFFF
}

///|
/// Read one sample at logical sample index `idx` and return it scaled to
/// 0..255 (bit depths 1/2/4/8/16).
fn png_sample8(
  row : FixedArray[Int32],
  idx : Int32,
  bit_depth : Int32,
) -> Int32 {
  if bit_depth == 16 {
    ((row[idx * 2] << 8) | row[idx * 2 + 1]) >> 8
  } else if bit_depth == 8 {
    row[idx]
  } else {
    let per_byte = 8 / bit_depth
    let byte_idx = idx / per_byte
    let shift = (per_byte - 1 - idx % per_byte) * bit_depth
    let maxv = (1 << bit_depth) - 1
    ((row[byte_idx] >> shift) & maxv) * 255 / maxv
  }
}

///|
/// Read a palette index (bit depths 1/2/4/8).
fn png_index_at(
  row : FixedArray[Int32],
  px : Int32,
  bit_depth : Int32,
) -> Int32 {
  if bit_depth == 8 {
    row[px]
  } else {
    let per_byte = 8 / bit_depth
    let byte_idx = px / per_byte
    let shift = (per_byte - 1 - px % per_byte) * bit_depth
    (row[byte_idx] >> shift) & ((1 << bit_depth) - 1)
  }
}

///|
/// Expand one unfiltered pass scanline into the grayscale output rows.
/// Returns false when a palette index is out of range.
fn png_convert_row(
  cur : FixedArray[Int32],
  gray_row : FixedArray[Int32],
  pass_w : Int32,
  x0 : Int32,
  dx : Int32,
  color_type : Int32,
  bit_depth : Int32,
  plte : Bytes,
) -> Bool {
  if color_type == 0 {
    for px = 0; px < pass_w; px = px + 1 {
      gray_row[x0 + px * dx] = png_sample8(cur, px, bit_depth)
    }
  } else if color_type == 2 {
    for px = 0; px < pass_w; px = px + 1 {
      let r = png_sample8(cur, px * 3, bit_depth)
      let g = png_sample8(cur, px * 3 + 1, bit_depth)
      let b = png_sample8(cur, px * 3 + 2, bit_depth)
      gray_row[x0 + px * dx] = (r * 299 + g * 587 + b * 114) / 1000
    }
  } else if color_type == 3 {
    let plen = plte.length()
    for px = 0; px < pass_w; px = px + 1 {
      let idx = png_index_at(cur, px, bit_depth)
      let off = idx * 3
      if off + 2 >= plen {
        return false
      }
      let r = plte[off].to_int() & 0xFF
      let g = plte[off + 1].to_int() & 0xFF
      let b = plte[off + 2].to_int() & 0xFF
      gray_row[x0 + px * dx] = (r * 299 + g * 587 + b * 114) / 1000
    }
  } else if color_type == 4 {
    for px = 0; px < pass_w; px = px + 1 {
      gray_row[x0 + px * dx] = png_sample8(cur, px * 2, bit_depth)
    }
  } else {
    for px = 0; px < pass_w; px = px + 1 {
      let r = png_sample8(cur, px * 4, bit_depth)
      let g = png_sample8(cur, px * 4 + 1, bit_depth)
      let b = png_sample8(cur, px * 4 + 2, bit_depth)
      gray_row[x0 + px * dx] = (r * 299 + g * 587 + b * 114) / 1000
    }
  }
  true
}
