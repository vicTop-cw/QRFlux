/// Edge-case tests for the image-entry primitives (blackbox, @qr.pub only):
/// empty / ragged bitmaps, out-of-range pixel clamping, degenerate flat or
/// single-tone images, adaptive binarizer tile validation and flat-tile
/// fallback. These lock the error branches of binarize_bitmap,
/// adaptive_binarize_bitmap and decode_from_pixels.

///|
/// Build a grayscale image from rows given as arrays.
fn iee_gray(rows : Array[Array[Int32]]) -> FixedArray[FixedArray[Int32]] {
  let h = rows.length()
  let out : FixedArray[FixedArray[Int32]] = FixedArray::make(
    h,
    FixedArray::make(0, 0),
  )
  for y = 0; y < h; y = y + 1 {
    let row = rows[y]
    out[y] = FixedArray::make(row.length(), 0)
    for x = 0; x < row.length(); x = x + 1 {
      out[y][x] = row[x]
    }
  }
  out
}

///|
test "image entry edge: binarize empty and ragged rejected" {
  let empty : FixedArray[FixedArray[Int32]] = FixedArray::make(
    0,
    FixedArray::make(0, 0),
  )
  assert_true(@qr.binarize_bitmap(empty) is None)
  let empty_row = iee_gray([[]])
  assert_true(@qr.binarize_bitmap(empty_row) is None)
  let ragged = iee_gray([[0, 255], [0, 255, 0]])
  assert_true(@qr.binarize_bitmap(ragged) is None)
}

///|
test "image entry edge: binarize clamps out-of-range pixels" {
  let g = iee_gray([[-100, 300], [-100, 300]])
  let bits = match @qr.binarize_bitmap(g) {
    Some(b) => b
    None => {
      assert_true(false)
      return
    }
  }
  assert_true(bits[0][0] == true)
  assert_true(bits[0][1] == false)
  assert_true(bits[1][0] == true)
  assert_true(bits[1][1] == false)
}

///|
test "image entry edge: single-tone and flat images rejected" {
  let flat32 = iee_gray([[100, 150], [200, 250]])
  // Two levels are fine, but a single level everywhere is degenerate.
  let one_level = iee_gray([[128, 128], [128, 128]])
  assert_true(@qr.binarize_bitmap(one_level) is None)
  assert_true(@qr.decode_from_pixels(one_level) is None)
  let all_black = iee_gray([[0, 0], [0, 0]])
  assert_true(@qr.binarize_bitmap(all_black) is None)
  let all_white = iee_gray([[255, 255], [255, 255]])
  assert_true(@qr.binarize_bitmap(all_white) is None)
  // Sanity: a two-level 2x2 image still binarizes.
  assert_true(@qr.binarize_bitmap(flat32) is Some(_))
}

///|
test "image entry edge: adaptive binarize degenerate inputs" {
  let empty : FixedArray[FixedArray[Int32]] = FixedArray::make(
    0,
    FixedArray::make(0, 0),
  )
  assert_true(@qr.adaptive_binarize_bitmap(empty, 64) is None)
  let ragged = iee_gray([[0, 255], [0, 255, 0]])
  assert_true(@qr.adaptive_binarize_bitmap(ragged, 64) is None)
  // Tile size below 8 is rejected.
  let two_level = iee_gray([[0, 255], [255, 0]])
  assert_true(@qr.adaptive_binarize_bitmap(two_level, 4) is None)
  // Flat image has a degenerate global histogram -> None.
  let flat : Array[Array[Int32]] = []
  for y = 0; y < 16; y = y + 1 {
    let row : Array[Int32] = []
    for _x = 0; _x < 16; _x = _x + 1 {
      row.push(200)
    }
    flat.push(row)
  }
  assert_true(@qr.adaptive_binarize_bitmap(iee_gray(flat), 64) is None)
}

///|
test "image entry edge: adaptive binarize flat-tile fallback" {
  // 128x128 white canvas with a 32x32 black block in the top-left corner.
  // The global histogram is bimodal (global Otsu works), while the right
  // half tiles are flat and must fall back to the global threshold.
  let h = 128
  let w = 128
  let g : FixedArray[FixedArray[Int32]] = FixedArray::make(
    h,
    FixedArray::make(w, 255),
  )
  for y = 0; y < h; y = y + 1 {
    g[y] = FixedArray::make(w, 255)
  }
  for y = 0; y < 32; y = y + 1 {
    for x = 0; x < 32; x = x + 1 {
      g[y][x] = 0
    }
  }
  let bits = match @qr.adaptive_binarize_bitmap(g, 32) {
    Some(b) => b
    None => {
      assert_true(false)
      return
    }
  }
  // Black block -> dark (true); flat white tiles -> light (false).
  assert_true(bits[10][10] == true)
  assert_true(bits[10][64] == false)
  assert_true(bits[100][100] == false)
}

///|
test "image entry edge: decode_from_pixels empty and ragged returns None" {
  let empty : FixedArray[FixedArray[Int32]] = FixedArray::make(
    0,
    FixedArray::make(0, 0),
  )
  assert_true(@qr.decode_from_pixels(empty) is None)
  let ragged = iee_gray([[0, 255], [0, 255, 0]])
  assert_true(@qr.decode_from_pixels(ragged) is None)
  let empty_row = iee_gray([[]])
  assert_true(@qr.decode_from_pixels(empty_row) is None)
}
