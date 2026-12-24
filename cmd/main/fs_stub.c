#include <moonbit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
  #include <windows.h>
  #define PLATFORM_WINDOWS 1
#else
  #include <sys/stat.h>
  #include <errno.h>
  #include <dirent.h>
  #define PLATFORM_WINDOWS 0
#endif

MOONBIT_FFI_EXPORT
int32_t moonbit_write_file(moonbit_bytes_t path, moonbit_bytes_t content) {
  int32_t path_len = Moonbit_array_length(path);
  int32_t content_len = Moonbit_array_length(content);
  if (path_len <= 0 || path_len >= 1024) {
    return -1;
  }
  for (int32_t i = 0; i < path_len; i++) {
    if (path[i] == 0) {
      return -1;
    }
  }
  char path_buf[1024];
  memcpy(path_buf, path, path_len);
  path_buf[path_len] = '\0';
  FILE *fp = fopen(path_buf, "wb");
  if (!fp) {
    return -2;
  }
  int32_t written = (int32_t)fwrite(content, 1, (size_t)content_len, fp);
  fclose(fp);
  if (written != content_len) {
    return -3;
  }
  return 0;
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonbit_read_file(moonbit_bytes_t path) {
  int32_t path_len = Moonbit_array_length(path);
  if (path_len <= 0 || path_len >= 1024) {
    return moonbit_alloc_bytes(0);
  }
  for (int32_t i = 0; i < path_len; i++) {
    if (path[i] == 0) {
      return moonbit_alloc_bytes(0);
    }
  }
  char path_buf[1024];
  memcpy(path_buf, path, path_len);
  path_buf[path_len] = '\0';
  FILE *fp = fopen(path_buf, "rb");
  if (!fp) {
    return moonbit_alloc_bytes(0);
  }
  fseek(fp, 0, SEEK_END);
  long size = ftell(fp);
  fseek(fp, 0, SEEK_SET);
  if (size <= 0) {
    fclose(fp);
    return moonbit_alloc_bytes(0);
  }
  moonbit_bytes_t result = moonbit_alloc_bytes(size);
  if (!result) {
    fclose(fp);
    return moonbit_alloc_bytes(0);
  }
  size_t read = fread(result, 1, (size_t)size, fp);
  fclose(fp);
  if (read != (size_t)size) {
    return moonbit_alloc_bytes(0);
  }
  return result;
}

MOONBIT_FFI_EXPORT
int32_t moonbit_mkdir_p(moonbit_bytes_t path) {
  int32_t path_len = Moonbit_array_length(path);
  if (path_len <= 0 || path_len >= 1024) {
    return -1;
  }
  for (int32_t i = 0; i < path_len; i++) {
    if (path[i] == 0) {
      return -1;
    }
  }
  char path_buf[1024];
  memcpy(path_buf, path, path_len);
  path_buf[path_len] = '\0';
#if PLATFORM_WINDOWS
  for (int i = 0; i < path_len; i++) {
    if (path_buf[i] == '/' || path_buf[i] == '\\') {
      char save = path_buf[i];
      path_buf[i] = '\0';
      if (path_buf[0] != '\0') {
        int len = strlen(path_buf);
        if (len > 0 && path_buf[len - 1] != ':') {
          CreateDirectoryA(path_buf, NULL);
        }
      }
      path_buf[i] = save;
    }
  }
  if (CreateDirectoryA(path_buf, NULL)) {
    return 0;
  }
  if (GetLastError() == ERROR_ALREADY_EXISTS) {
    return 0;
  }
  return -2;
#else
  for (int i = 1; i < path_len; i++) {
    if (path_buf[i] == '/') {
      char save = path_buf[i];
      path_buf[i] = '\0';
      mkdir(path_buf, 0755);
      path_buf[i] = save;
    }
  }
  if (mkdir(path_buf, 0755) == 0) {
    return 0;
  }
  if (errno == EEXIST) {
    return 0;
  }
  return -2;
#endif
}

MOONBIT_FFI_EXPORT
int32_t moonbit_delete_file(moonbit_bytes_t path) {
  int32_t path_len = Moonbit_array_length(path);
  if (path_len <= 0 || path_len >= 1024) {
    return -1;
  }
  for (int32_t i = 0; i < path_len; i++) {
    if (path[i] == 0) {
      return -1;
    }
  }
  char path_buf[1024];
  memcpy(path_buf, path, path_len);
  path_buf[path_len] = '\0';
#if PLATFORM_WINDOWS
  if (DeleteFileA(path_buf)) {
    return 0;
  }
  if (GetLastError() == ERROR_FILE_NOT_FOUND) {
    return 0;
  }
  return -2;
#else
  if (remove(path_buf) == 0) {
    return 0;
  }
  if (errno == ENOENT) {
    return 0;
  }
  return -2;
#endif
}

MOONBIT_FFI_EXPORT
moonbit_bytes_t moonbit_list_dir(moonbit_bytes_t path) {
  int32_t path_len = Moonbit_array_length(path);
  if (path_len <= 0 || path_len >= 1024) {
    return moonbit_alloc_bytes(0);
  }
  for (int32_t i = 0; i < path_len; i++) {
    if (path[i] == 0) {
      return moonbit_alloc_bytes(0);
    }
  }
  char path_buf[1024];
  memcpy(path_buf, path, path_len);
  path_buf[path_len] = '\0';
  size_t cap = 256;
  size_t len = 0;
  char *out = (char *)malloc(cap);
  if (!out) {
    return moonbit_alloc_bytes(0);
  }
#ifdef _WIN32
  char pat[1100];
  snprintf(pat, sizeof(pat), "%s\\*", path_buf);
  WIN32_FIND_DATAA fd;
  HANDLE h = FindFirstFileA(pat, &fd);
  if (h == INVALID_HANDLE_VALUE) {
    free(out);
    return moonbit_alloc_bytes(0);
  }
  do {
    if (strcmp(fd.cFileName, ".") == 0 || strcmp(fd.cFileName, "..") == 0) {
      continue;
    }
    if (fd.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) {
      continue;
    }
    size_t nlen = strlen(fd.cFileName);
    while (len + nlen + 2 > cap) {
      cap *= 2;
      char *grown = (char *)realloc(out, cap);
      if (!grown) {
        free(out);
        FindClose(h);
        return moonbit_alloc_bytes(0);
      }
      out = grown;
    }
    memcpy(out + len, fd.cFileName, nlen);
    len += nlen;
    out[len++] = '\n';
  } while (FindNextFileA(h, &fd));
  FindClose(h);
#else
  DIR *d = opendir(path_buf);
  if (!d) {
    free(out);
    return moonbit_alloc_bytes(0);
  }
  struct dirent *ent;
  while ((ent = readdir(d)) != NULL) {
    if (strcmp(ent->d_name, ".") == 0 || strcmp(ent->d_name, "..") == 0) {
      continue;
    }
    size_t nlen = strlen(ent->d_name);
    while (len + nlen + 2 > cap) {
      cap *= 2;
      char *grown = (char *)realloc(out, cap);
      if (!grown) {
        free(out);
        closedir(d);
        return moonbit_alloc_bytes(0);
      }
      out = grown;
    }
    memcpy(out + len, ent->d_name, nlen);
    len += nlen;
    out[len++] = '\n';
  }
  closedir(d);
#endif
  moonbit_bytes_t res = moonbit_alloc_bytes((int32_t)len);
  if (res && len > 0) {
    memcpy(res, out, len);
  }
  free(out);
  return res;
}
