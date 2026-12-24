/// Whitebox tests for malformed bitstream error branches in decode_segments,
/// the zero-syndrome early return in rs_correct, and the perspective fallback
/// guard when finder geometry is invalid.

///|
fn wb_push_bits(dst : Array[Int32], value : Int32, nbits : Int32) -> Unit {
  let mut i = nbits - 1
  while i >= 0 {
    dst.push((value >> i) & 1)
    i = i - 1
  }
}

///|
fn wb_pack_bits(bits : Array[Int32]) -> FixedArray[Int32] {
  let n = (bits.length() + 7) / 8
  let out = FixedArray::make(n, 0)
  for i = 0; i < bits.length(); i = i + 1 {
    if bits[i] != 0 {
      out[i / 8] = out[i / 8] | (1 << (7 - i % 8))
    }
  }
  out
}

///|
test "wb decode_segments byte mode truncated count field" {
  // 0100 (byte mode) + 4 pad bits = 8 bits; char count needs 8 more bits.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 4, 4)
  wb_push_bits(bits, 0, 4)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments byte mode count exceeds data" {
  // mode 4 + count 10 (8 bits) + 4 pad bits = 16 bits; 10 bytes don't fit.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 4, 4)
  wb_push_bits(bits, 10, 8)
  wb_push_bits(bits, 0, 4)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments numeric value over 999" {
  // mode 1 (4) + count 3 (10) + 10-bit value 1000 -> invalid BCD group.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 1, 4)
  wb_push_bits(bits, 3, 10)
  wb_push_bits(bits, 1000, 10)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments numeric two-digit group truncated" {
  // mode 1 + count 2 (10) + 2 pad bits = 16 bits; 7-bit group doesn't fit.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 1, 4)
  wb_push_bits(bits, 2, 10)
  wb_push_bits(bits, 0, 2)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments numeric single-digit group truncated" {
  // mode 1 + count 1 (10) + 2 pad bits = 16 bits; 4-bit group doesn't fit.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 1, 4)
  wb_push_bits(bits, 1, 10)
  wb_push_bits(bits, 0, 2)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments alphanumeric truncated count field" {
  // mode 2 (4) + 4 pad bits = 8 bits; alphanumeric count needs 9 more bits.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 2, 4)
  wb_push_bits(bits, 0, 4)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments alphanumeric pair truncated" {
  // mode 2 + count 2 (9) + 3 pad bits = 16 bits; 11-bit pair doesn't fit.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 2, 4)
  wb_push_bits(bits, 2, 9)
  wb_push_bits(bits, 0, 3)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments alphanumeric pair out of range" {
  // mode 2 + count 2 (9) + 11-bit value 2025 (45*45) = 24 bits.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 2, 4)
  wb_push_bits(bits, 2, 9)
  wb_push_bits(bits, 2025, 11)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb decode_segments alphanumeric single truncated" {
  // mode 2 + count 1 (9) + 3 pad bits = 16 bits; 6-bit single doesn't fit.
  let bits : Array[Int32] = []
  wb_push_bits(bits, 2, 4)
  wb_push_bits(bits, 1, 9)
  wb_push_bits(bits, 0, 3)
  assert_true(decode_segments(wb_pack_bits(bits), 1) is None)
}

///|
test "wb rs_correct zero syndromes returns codeword" {
  let cw = FixedArray::make(8, 0)
  for i = 0; i < 8; i = i + 1 {
    cw[i] = i + 1
  }
  let syndromes = FixedArray::make(4, 0)
  match rs_correct(cw, syndromes, 4) {
    Some(r) => {
      assert_true(r.length() == 8)
      assert_true(r[0] == 1)
      assert_true(r[7] == 8)
    }
    None => assert_true(false)
  }
}

///|
test "wb try_decode_perspective invalid geometry returns None" {
  let bits : FixedArray[FixedArray[Bool]] = FixedArray::make(
    1,
    FixedArray::make(1, false),
  )
  let p0 : FinderPoint = { cx: 0.0, cy: 0.0, unit_px: 1.0, }
  let p1 : FinderPoint = { cx: 0.0, cy: 10.0, unit_px: 1.0, }
  assert_true(try_decode_perspective(bits, p0, p0, p1) is None)
}
