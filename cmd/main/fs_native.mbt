///|
#cfg(target="native")
#borrow(path, content)
extern "C" fn c_write_file(path : Bytes, content : Bytes) -> Int32 = "moonbit_write_file"

///|
#cfg(target="native")
#borrow(path)
extern "C" fn c_mkdir_p(path : Bytes) -> Int32 = "moonbit_mkdir_p"

///|
#cfg(target="native")
fn validate_path(path : String) -> Bool {
  let parts = path.split("/").to_array()
  for i = 0; i < parts.length(); i = i + 1 {
    if parts[i].to_owned() == ".." {
      return false
    }
  }
  let parts2 = path.split("\\").to_array()
  for i = 0; i < parts2.length(); i = i + 1 {
    if parts2[i].to_owned() == ".." {
      return false
    }
  }
  true
}

///|
#cfg(target="native")
fn write_file_impl(path : String, content : Bytes) -> Int32 {
  if !validate_path(path) {
    return -4
  }
  c_write_file(@utf8.encode(path), content)
}

///|
#cfg(target="native")
fn mkdir_impl(path : String) -> Int32 {
  if !validate_path(path) {
    return -4
  }
  c_mkdir_p(@utf8.encode(path))
}

///|
#cfg(target="native")
#borrow(path)
extern "C" fn c_read_file(path : Bytes) -> Bytes = "moonbit_read_file"

///|
#cfg(target="native")
fn read_file_impl(path : String) -> Bytes {
  if !validate_path(path) {
    return Bytes::make(0, 0)
  }
  c_read_file(@utf8.encode(path))
}

///|
#cfg(target="native")
#borrow(path)
extern "C" fn c_delete_file(path : Bytes) -> Int32 = "moonbit_delete_file"

///|
#cfg(target="native")
fn delete_file_impl(path : String) -> Int32 {
  if !validate_path(path) {
    return -4
  }
  c_delete_file(@utf8.encode(path))
}
