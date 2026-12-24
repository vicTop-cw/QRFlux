/// Whitebox tests for defensive/degenerate branches in the image-entry
/// geometry helpers, PNG helpers and BMP mask helpers. Same package, so
/// private functions can be driven directly with crafted values.

///|
test "wb rle_line empty row and alignment short row" {
  let empty : FixedArray[FixedArray[Bool]] = FixedArray::make(
    1,
    FixedArray::make(0, false),
  )
  let (d, l, s) = rle_line(empty, 0, 0)
  assert_true(d.length() == 0)
  assert_true(l.length() == 0)
  assert_true(s.length() == 0)
  let short : FixedArray[FixedArray[Bool]] = FixedArray::make(
    1,
    FixedArray::make(3, false),
  )
  assert_true(scan_alignment_hits(short, 0, 0).length() == 0)
}

///|
test "wb estimate_size degenerate geometry" {
  let p0 : FinderPoint = { cx: 0.0, cy: 0.0, unit_px: 1.0, }
  let p1 : FinderPoint = { cx: 0.0, cy: 10.0, unit_px: 1.0, }
  // Coincident tl/tr -> zero horizontal distance.
  assert_true(estimate_size(p0, p0, p1) is None)
  // Equal legs but zero module size.
  let z : FinderPoint = { cx: 0.0, cy: 0.0, unit_px: 0.0, }
  let trz : FinderPoint = { cx: 10.0, cy: 0.0, unit_px: 0.0, }
  let blz : FinderPoint = { cx: 0.0, cy: 10.0, unit_px: 0.0, }
  assert_true(estimate_size(z, trz, blz) is None)
}

///|
test "wb solve_linear_8 singular returns None" {
  let a : FixedArray[FixedArray[Double]] = FixedArray::make(
    8,
    FixedArray::make(8, 0.0),
  )
  for i = 0; i < 8; i = i + 1 {
    a[i] = FixedArray::make(8, 0.0)
  }
  let b = FixedArray::make(8, 0.0)
  assert_true(solve_linear_8(a, b) is None)
}

///|
test "wb find_alignment_point tiny radius and zero denominator" {
  let bits : FixedArray[FixedArray[Bool]] = FixedArray::make(
    2,
    FixedArray::make(2, false),
  )
  for y = 0; y < 2; y = y + 1 {
    bits[y] = FixedArray::make(2, false)
  }
  assert_true(find_alignment_point(bits, 0.0, 0.0, 0.5) is None)
  // Search window clamps to zero at the top-left border.
  let bits4 : FixedArray[FixedArray[Bool]] = FixedArray::make(
    4,
    FixedArray::make(4, false),
  )
  for y = 0; y < 4; y = y + 1 {
    bits4[y] = FixedArray::make(4, false)
  }
  assert_true(find_alignment_point(bits4, 0.0, 0.0, 2.0) is None)
  // h[6] = -2 makes den = h[6]*u + 1 == 0 at u = 0.5 (first module).
  let h : FixedArray[Double] = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, -2.0, 0.0]
  let mat = sample_matrix_homography(bits, h, 2)
  assert_true(mat.length() == 2)
  assert_true(mat[0].length() == 2)
}

///|
test "wb png_paeth all predictor branches" {
  // pa <= pb && pa <= pc -> returns a
  assert_true(png_paeth(10, 10, 10) == 10)
  // pb <= pc -> returns b
  assert_true(png_paeth(10, 20, 0) == 20)
  // else -> returns c
  assert_true(png_paeth(100, 10, 60) == 60)
}

///|
test "wb bmp_mask_channel zero width" {
  assert_true(bmp_mask_channel(255, 0, 0, 0) == 0)
  assert_true(bmp_mask_channel(0xF800, 0xF800, 11, 5) == 255)
}
