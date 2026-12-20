/// BMP decoder: byte stream -> grayscale bitmap.
/// Covers the formats that appear on Windows desktops and clipboard
/// pipelines: BI_RGB at 1/4/8/16/24/32 bpp (palette / 5-5-5 / BGR(A)),
/// BI_BITFIELDS (16/32 bpp masks), BI_RLE8 and BI_RLE4, bottom-up or
/// top-down (negative height). Everything else (PNG-inside-BMP, ...) is
/// rejected with None rather than mis-decoded.

///|
/// Read a little-endian u32 from a byte view at offset.
fn bmp_u32(data : BytesView, off : Int32) -> Int32 {
  data[off].to_int() |
  (data[off + 1].to_int() << 8) |
  (data[off + 2].to_int() << 16) |
  (data[off + 3].to_int() << 24)
}

///|
/// Read a little-endian u16 from a byte view at offset.
fn bmp_u16(data : BytesView, off : Int32) -> Int32 {
  data[off].to_int() | (data[off + 1].to_int() << 8)
}

///|
/// Read a little-endian i32 (signed) from a byte view at offset.
/// MoonBit Int is 32-bit and `<<` wraps to two's complement on both
/// backends, so the bit pattern from bmp_u32 already carries the sign.
fn bmp_i32(data : BytesView, off : Int32) -> Int32 {
  bmp_u32(data, off)
}

///|
/// Decode a BMP into a grayscale bitmap (0..255).
/// Supported: BI_RGB 1/4/8 bpp palette, 16 bpp (5-5-5), 24 bpp (BGR),
/// 32 bpp (BGRA/BGRX); BI_BITFIELDS 16/32 bpp; BI_RLE8 / BI_RLE4;
/// bottom-up (positive height) and top-down (negative height) scan order.
/// Returns None for unsupported or corrupt input.
pub fn decode_bmp_gray(bmp : BytesView) -> FixedArray[FixedArray[Int32]]? {
  let n = bmp.length()
  // BITMAPFILEHEADER is 14 bytes, BITMAPINFOHEADER at least 40.
  if n < 14 + 40 {
    return None
  }
  // Signature 'BM'
  if bmp[0].to_int() != 0x42 || bmp[1].to_int() != 0x4D {
    return None
  }
  let data_offset = bmp_u32(bmp, 10)
  let header_size = bmp_u32(bmp, 14)
  if header_size < 40 {
    return None
  }
  let width = bmp_i32(bmp, 18)
  let height_signed = bmp_i32(bmp, 22)
  let bpp = bmp_u16(bmp, 28)
  let compression = bmp_u32(bmp, 30)
  if width <= 0 ||
    width > 32767 ||
    height_signed == 0 ||
    height_signed.abs() > 32767 {
    return None
  }
  // Compression: BI_RGB(0), BI_RLE8(1), BI_RLE4(2), BI_BITFIELDS(3/6).
  let is_rle8 = compression == 1
  let is_rle4 = compression == 2
  let is_rle = is_rle8 || is_rle4
  let is_bitfields = compression == 3 || compression == 6
  if is_rle8 && bpp != 8 {
    return None
  }
  if is_rle4 && bpp != 4 {
    return None
  }
  if is_bitfields {
    if bpp != 16 && bpp != 32 {
      return None
    }
  } else if !is_rle && compression != 0 {
    return None
  }
  if bpp != 1 && bpp != 4 && bpp != 8 && bpp != 16 && bpp != 24 && bpp != 32 {
    return None
  }
  let bottom_up = height_signed > 0
  let height = height_signed.abs()
  let palette_offset = 14 + header_size
  // Palette: 4 bytes per entry (BGRX) for bpp <= 8.
  let palette_count = if bpp <= 8 {
    // ColorsUsed field at offset 46; 0 means the full 2^bpp table.
    let used = bmp_u32(bmp, 46)
    if used == 0 {
      1 << bpp
    } else if used > 1 << bpp {
      1 << bpp
    } else {
      used
    }
  } else {
    0
  }
  if palette_offset + palette_count * 4 > n {
    return None
  }
  // Read the palette into gray values (luma of BGRX).
  let pal : FixedArray[Int32] = FixedArray::make(palette_count, 0)
  for i = 0; i < palette_count; i = i + 1 {
    let b = bmp[palette_offset + i * 4].to_int() & 0xFF
    let g = bmp[palette_offset + i * 4 + 1].to_int() & 0xFF
    let r = bmp[palette_offset + i * 4 + 2].to_int() & 0xFF
    pal[i] = (r * 299 + g * 587 + b * 114) / 1000
  }
  // Channel masks for 16bpp BI_RGB (default 5-5-5) and BI_BITFIELDS.
  let mut rm = 0
  let mut gm = 0
  let mut bm = 0
  if is_bitfields {
    if n < 66 {
      return None
    }
    rm = bmp_u32(bmp, 54)
    gm = bmp_u32(bmp, 58)
    bm = bmp_u32(bmp, 62)
    if rm == 0 || gm == 0 || bm == 0 {
      return None
    }
  } else if bpp == 16 {
    rm = 0x7C00
    gm = 0x03E0
    bm = 0x001F
  }
  let rshift = bmp_mask_shift(rm)
  let rbits = bmp_mask_bits(rm)
  let gshift = bmp_mask_shift(gm)
  let gbits = bmp_mask_bits(gm)
  let bshift = bmp_mask_shift(bm)
  let bbits = bmp_mask_bits(bm)
  // Output grayscale bitmap; allocate each row up front because the write
  // index in bottom-up files is the transposed row y.
  let gray : FixedArray[FixedArray[Int32]] = FixedArray::make(
    height,
    FixedArray::make(width, 255),
  )
  for i = 0; i < height; i = i + 1 {
    gray[i] = FixedArray::make(width, 255)
  }
  if is_rle {
    if data_offset < 0 || data_offset >= n {
      return None
    }
    let mut x = 0
    let mut row = 0
    let mut p = data_offset
    let mut finished = false
    while !finished {
      if p + 1 >= n {
        return None
      }
      let count = bmp[p].to_int() & 0xFF
      let val = bmp[p + 1].to_int() & 0xFF
      p = p + 2
      if count > 0 {
        for k = 0; k < count; k = k + 1 {
          let idx = if is_rle8 {
            val
          } else if k % 2 == 0 {
            (val >> 4) & 0xF
          } else {
            val & 0xF
          }
          if row < height && x < width {
            let y = if bottom_up { height - 1 - row } else { row }
            gray[y][x] = if idx < palette_count { pal[idx] } else { 255 }
          }
          x = x + 1
        }
      } else if val == 0 {
        x = 0
        row = row + 1
      } else if val == 1 {
        finished = true
      } else if val == 2 {
        if p + 1 >= n {
          return None
        }
        let dx = bmp[p].to_int() & 0xFF
        let dy = bmp[p + 1].to_int() & 0xFF
        p = p + 2
        x = x + dx
        row = row + dy
      } else if is_rle8 {
        if p + val > n {
          return None
        }
        for k = 0; k < val; k = k + 1 {
          let idx = bmp[p + k].to_int() & 0xFF
          if row < height && x < width {
            let y = if bottom_up { height - 1 - row } else { row }
            gray[y][x] = if idx < palette_count { pal[idx] } else { 255 }
          }
          x = x + 1
        }
        p = p + val
        if val % 2 == 1 {
          p = p + 1
        }
        if p > n {
          return None
        }
      } else {
        let bytes = (val + 1) / 2
        if p + bytes > n {
          return None
        }
        for k = 0; k < val; k = k + 1 {
          let byte = bmp[p + k / 2].to_int() & 0xFF
          let idx = if k % 2 == 0 { (byte >> 4) & 0xF } else { byte & 0xF }
          if row < height && x < width {
            let y = if bottom_up { height - 1 - row } else { row }
            gray[y][x] = if idx < palette_count { pal[idx] } else { 255 }
          }
          x = x + 1
        }
        p = p + bytes
        if bytes % 2 == 1 {
          p = p + 1
        }
        if p > n {
          return None
        }
      }
    }
    return Some(gray)
  }
  // Row layout: bytes per row padded to a 4-byte boundary.
  let bits_per_row = width * bpp
  let row_len = (bits_per_row + 7) / 8
  let stride = (row_len + 3) / 4 * 4
  if data_offset + stride * height > n {
    return None
  }
  let pixels_at = data_offset
  for row = 0; row < height; row = row + 1 {
    // Bottom-up bitmaps store the bottom row first.
    let y = if bottom_up { height - 1 - row } else { row }
    let base = pixels_at + row * stride
    if bpp == 24 {
      for x = 0; x < width; x = x + 1 {
        let o = base + x * 3
        let b = bmp[o].to_int() & 0xFF
        let g = bmp[o + 1].to_int() & 0xFF
        let r = bmp[o + 2].to_int() & 0xFF
        gray[y][x] = (r * 299 + g * 587 + b * 114) / 1000
      }
    } else if bpp == 32 {
      for x = 0; x < width; x = x + 1 {
        let o = base + x * 4
        if rm != 0 {
          let v = bmp_u32(bmp, o)
          let r = bmp_mask_channel(v, rm, rshift, rbits)
          let g = bmp_mask_channel(v, gm, gshift, gbits)
          let b = bmp_mask_channel(v, bm, bshift, bbits)
          gray[y][x] = (r * 299 + g * 587 + b * 114) / 1000
        } else {
          let b = bmp[o].to_int() & 0xFF
          let g = bmp[o + 1].to_int() & 0xFF
          let r = bmp[o + 2].to_int() & 0xFF
          gray[y][x] = (r * 299 + g * 587 + b * 114) / 1000
        }
      }
    } else if bpp == 16 {
      for x = 0; x < width; x = x + 1 {
        let o = base + x * 2
        let v = (bmp[o].to_int() & 0xFF) | ((bmp[o + 1].to_int() & 0xFF) << 8)
        let r = bmp_mask_channel(v, rm, rshift, rbits)
        let g = bmp_mask_channel(v, gm, gshift, gbits)
        let b = bmp_mask_channel(v, bm, bshift, bbits)
        gray[y][x] = (r * 299 + g * 587 + b * 114) / 1000
      }
    } else if bpp == 8 {
      for x = 0; x < width; x = x + 1 {
        let idx = bmp[base + x].to_int() & 0xFF
        gray[y][x] = if idx < palette_count { pal[idx] } else { 255 }
      }
    } else if bpp == 4 {
      // 4bpp packed palette indices, high nibble first.
      for x = 0; x < width; x = x + 1 {
        let byte = bmp[base + x / 2].to_int() & 0xFF
        let idx = if x % 2 == 0 { (byte >> 4) & 0xF } else { byte & 0xF }
        gray[y][x] = if idx < palette_count { pal[idx] } else { 255 }
      }
    } else {
      // bpp == 1: packed monochrome, MSB first.
      for x = 0; x < width; x = x + 1 {
        let byte = bmp[base + x / 8].to_int() & 0xFF
        let bit = (byte >> (7 - x % 8)) & 1
        gray[y][x] = if bit < palette_count { pal[bit] } else { 255 }
      }
    }
  }
  Some(gray)
}

///|
/// Position of the lowest set bit of a channel mask.
fn bmp_mask_shift(mask : Int32) -> Int32 {
  let mut s = 0
  while s < 32 && ((mask >> s) & 1) == 0 {
    s = s + 1
  }
  s
}

///|
/// Width (in bits) of the contiguous run starting at the lowest set bit.
fn bmp_mask_bits(mask : Int32) -> Int32 {
  let s = bmp_mask_shift(mask)
  let mut b = 0
  while s + b < 32 && ((mask >> (s + b)) & 1) != 0 {
    b = b + 1
  }
  b
}

///|
/// Extract a masked channel and scale it to 0..255.
fn bmp_mask_channel(
  v : Int32,
  mask : Int32,
  shift : Int32,
  bits : Int32,
) -> Int32 {
  if bits <= 0 {
    return 0
  }
  let raw = (v & mask) >> shift
  raw * 255 / ((1 << bits) - 1)
}
