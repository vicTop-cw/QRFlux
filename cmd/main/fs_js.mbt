///|
#cfg(target="js")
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
#cfg(target="js")
extern "js" fn js_write_file(path : String, content : Bytes) -> Int32 =
  #| (path, content) => {
  #|   try {
  #|     const fs = process.getBuiltinModule ? process.getBuiltinModule('node:fs') : require('node:fs');
  #|     fs.writeFileSync(path, Buffer.from(content));
  #|     return 0;
  #|   } catch (e) {
  #|     return -1;
  #|   }
  #| }

///|
#cfg(target="js")
extern "js" fn js_mkdir_p(path : String) -> Int32 =
  #| (path) => {
  #|   try {
  #|     const fs = process.getBuiltinModule ? process.getBuiltinModule('node:fs') : require('node:fs');
  #|     fs.mkdirSync(path, { recursive: true });
  #|     return 0;
  #|   } catch (e) {
  #|     return -1;
  #|   }
  #| }

///|
#cfg(target="js")
fn write_file_impl(path : String, content : Bytes) -> Int32 {
  if !validate_path(path) {
    return -4
  }
  js_write_file(path, content)
}

///|
#cfg(target="js")
fn mkdir_impl(path : String) -> Int32 {
  if !validate_path(path) {
    return -4
  }
  js_mkdir_p(path)
}

///|
#cfg(target="js")
extern "js" fn js_read_file(path : String) -> Bytes =
  #| (path) => {
  #|   try {
  #|     const fs = process.getBuiltinModule ? process.getBuiltinModule('node:fs') : require('node:fs');
  #|     return fs.readFileSync(path);
  #|   } catch (e) {
  #|     return new Uint8Array(0);
  #|   }
  #| }

///|
#cfg(target="js")
fn read_file_impl(path : String) -> Bytes {
  if !validate_path(path) {
    return Bytes::make(0, 0)
  }
  js_read_file(path)
}

///|
#cfg(target="js")
extern "js" fn js_delete_file(path : String) -> Int32 =
  #| (path) => {
  #|   try {
  #|     const fs = process.getBuiltinModule ? process.getBuiltinModule('node:fs') : require('node:fs');
  #|     fs.unlinkSync(path);
  #|     return 0;
  #|   } catch (e) {
  #|     if (e.code === 'ENOENT') { return 0; }
  #|     return -1;
  #|   }
  #| }

///|
#cfg(target="js")
fn delete_file_impl(path : String) -> Int32 {
  if !validate_path(path) {
    return -4
  }
  js_delete_file(path)
}

///|
#cfg(target="js")
extern "js" fn js_list_dir(path : String) -> String =
  #| (path) => {
  #|   try {
  #|     const fs = process.getBuiltinModule ? process.getBuiltinModule('node:fs') : require('node:fs');
  #|     return fs.readdirSync(path).map(String).sort().join('\n');
  #|   } catch (e) {
  #|     return '';
  #|   }
  #| }

///|
#cfg(target="js")
fn list_dir_impl(path : String) -> Array[String] {
  if !validate_path(path) {
    return []
  }
  let raw = js_list_dir(path)
  let out : Array[String] = []
  if raw.length() == 0 {
    return out
  }
  for part in raw.split("\n") {
    let s = part.to_owned()
    if s.length() > 0 {
      out.push(s)
    }
  }
  out
}
