#include <ruby.h>
#include <ruby/encoding.h>
#include <windows.h>
#include <sddl.h>
#include <limits.h>
#include <wchar.h>

#define REPLACE_FLAGS (ECONV_UNDEF_REPLACE | ECONV_INVALID_REPLACE)

/* All capacities include the terminator and count wchar_t units, not bytes.
 * Keep ordinary paths on the stack. Ruby owns larger temporary allocations
 * so that an exception during conversion or lookup cannot leak them. */
typedef struct {
  wchar_t local[MAX_PATH];
  wchar_t *data;
  size_t capacity;
  volatile VALUE storage;
} path_buffer;

static void init_buffer(path_buffer *buf) {
  buf->data = buf->local;
  buf->capacity = MAX_PATH;
  buf->storage = 0;
}

static void reserve(path_buffer *buf, size_t capacity, size_t keep) {
  if (capacity <= buf->capacity) return;
  if (capacity > LONG_MAX / sizeof(wchar_t)) rb_raise(rb_eArgError, "path too long");

  VALUE storage;
  wchar_t *data = rb_alloc_tmp_buffer(&storage, (long)(capacity * sizeof(wchar_t)));
  if (keep) wmemcpy(data, buf->data, keep);
  if (buf->storage) rb_free_tmp_buffer(&buf->storage);
  buf->data = data;
  buf->capacity = capacity;
  buf->storage = storage;
}

static void release_buffer(path_buffer *buf) {
  if (buf->storage) rb_free_tmp_buffer(&buf->storage);
}

static void win_error(const char *function, DWORD error) {
  rb_syserr_fail(rb_w32_map_errno(error), function);
}

static void normalize_slashes(wchar_t *path) {
  for (; *path; path++) {
    if (*path == L'/') *path = L'\\';
  }
}

static int has_drive(const wchar_t *path) {
  return ((path[0] >= L'A' && path[0] <= L'Z') ||
          (path[0] >= L'a' && path[0] <= L'z')) && path[1] == L':';
}

static int is_unc(const wchar_t *path) {
  return path[0] == L'\\' && path[1] == L'\\';
}

static VALUE utf8_string(const wchar_t *path) {
  int size = WideCharToMultiByte(CP_UTF8, 0, path, -1, NULL, 0, NULL, NULL);
  if (!size) win_error("WideCharToMultiByte", GetLastError());

  VALUE result = rb_utf8_str_new(NULL, size - 1);
  if (!WideCharToMultiByte(CP_UTF8, 0, path, -1, RSTRING_PTR(result), size, NULL, NULL))
    win_error("WideCharToMultiByte", GetLastError());
  return result;
}

static void read_path(path_buffer *buf, VALUE str) {
  if (rb_enc_get(str) != rb_utf8_encoding() && !rb_enc_str_asciionly_p(str))
    str = rb_str_encode(str, rb_enc_from_encoding(rb_utf8_encoding()), REPLACE_FLAGS, Qnil);

  /* The UTF-8 byte count bounds the number of UTF-16 code units. */
  size_t capacity = (size_t)RSTRING_LEN(str) + 1;
  reserve(buf, capacity, 0);
  if (!MultiByteToWideChar(CP_UTF8, 0, StringValueCStr(str), -1, buf->data, (int)capacity))
    win_error("MultiByteToWideChar", GetLastError());
  normalize_slashes(buf->data);
}

/* The suffix lives in a different buffer, so growing base cannot invalidate it. */
static void append_path(path_buffer *base, const wchar_t *suffix) {
  size_t len = wcslen(base->data);
  size_t extra = wcslen(suffix);
  int separator = len && extra && base->data[len - 1] != L'\\' && suffix[0] != L'\\';
  reserve(base, len + separator + extra + 1, len);
  if (separator) base->data[len++] = L'\\';
  wmemcpy(base->data + len, suffix, extra + 1);
}

static int read_env(path_buffer *buf, const wchar_t *name) {
  for (;;) {
    SetLastError(ERROR_SUCCESS);
    DWORD size = GetEnvironmentVariableW(name, buf->data, (DWORD)buf->capacity);
    if (!size) {
      DWORD error = GetLastError();
      if (error == ERROR_ENVVAR_NOT_FOUND || error == ERROR_SUCCESS) return 0;
      win_error("GetEnvironmentVariable", error);
    }
    if (size < buf->capacity) return 1;
    reserve(buf, size, 0);
  }
}

static void current_home(path_buffer *home) {
  if (!read_env(home, L"HOME") && !read_env(home, L"USERPROFILE")) {
    path_buffer tail;
    init_buffer(&tail);
    if (!read_env(home, L"HOMEDRIVE") || !read_env(&tail, L"HOMEPATH"))
      rb_raise(rb_eArgError, "couldn't find HOME environment -- expanding '~'");
    append_path(home, tail.data);
    release_buffer(&tail);
  }

  normalize_slashes(home->data);
  if (!has_drive(home->data) && home->data[0] != L'\\')
    rb_raise(rb_eArgError, "non-absolute home");
}

static void user_home(path_buffer *home, const wchar_t *user) {
  BYTE sid[SECURITY_MAX_SID_SIZE];
  wchar_t domain[MAX_PATH];
  DWORD sid_size = sizeof(sid), domain_size = MAX_PATH;
  SID_NAME_USE use;
  LPWSTR sid_string;
  wchar_t key[256];
  const wchar_t *prefix = L"SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion\\ProfileList\\";

  if (!LookupAccountNameW(NULL, user, sid, &sid_size, domain, &domain_size, &use))
    rb_raise(rb_eArgError, "can't find user '%" PRIsVALUE "'", utf8_string(user));
  if (!ConvertSidToStringSidW(sid, &sid_string))
    win_error("ConvertSidToStringSid", GetLastError());

  size_t prefix_len = wcslen(prefix), sid_len = wcslen(sid_string);
  if (prefix_len + sid_len >= _countof(key)) {
    LocalFree(sid_string);
    rb_raise(rb_eArgError, "profile key too long");
  }
  wmemcpy(key, prefix, prefix_len);
  wmemcpy(key + prefix_len, sid_string, sid_len + 1);
  LocalFree(sid_string);

  /* RegGetValue expands REG_EXPAND_SZ and guarantees a terminated string. */
  for (;;) {
    DWORD bytes = (DWORD)(home->capacity * sizeof(wchar_t));
    LONG error = RegGetValueW(HKEY_LOCAL_MACHINE, key, L"ProfileImagePath",
                              RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ, NULL, home->data, &bytes);
    if (error == ERROR_SUCCESS) break;
    if (error != ERROR_MORE_DATA) win_error("RegGetValue", error);
    reserve(home, bytes / sizeof(wchar_t) + 1, 0);
  }
  normalize_slashes(home->data);
}

static path_buffer *expand_tilde(path_buffer *path, path_buffer *home) {
  wchar_t *user = path->data + 1;
  wchar_t *suffix = wcschr(user, L'\\');
  if (suffix) *suffix++ = L'\0';
  if (*user) user_home(home, user);
  else current_home(home);
  if (suffix) append_path(home, suffix);
  return home;
}

/* A single leading slash uses the drive or UNC share of the base. */
static void keep_root(wchar_t *base) {
  if (has_drive(base)) {
    base[2] = L'\0';
  } else if (is_unc(base)) {
    wchar_t *share = wcschr(base + 2, L'\\');
    wchar_t *end = share ? wcschr(share + 1, L'\\') : NULL;
    if (end) *end = L'\0';
  } else {
    base[0] = L'\0';
  }
}

static VALUE full_path(const wchar_t *path) {
  path_buffer result;
  init_buffer(&result);
  DWORD len;
  for (;;) {
    len = GetFullPathNameW(path, (DWORD)result.capacity, result.data, NULL);
    if (!len) win_error("GetFullPathName", GetLastError());
    if (len < result.capacity) break;
    reserve(&result, len, 0);
  }

  wchar_t *data = result.data;
  for (DWORD i = 0; i < len; i++) {
    if (data[i] == L'\\') data[i] = L'/';
  }
  DWORD root = has_drive(data) ? 3 : 2;
  while (len > root && data[len - 1] == L'/') data[--len] = L'\0';
  while (len > root && data[len - 1] == L'.' && data[len - 2] != L'/')
    data[--len] = L'\0';

  VALUE str = utf8_string(data);
  release_buffer(&result);
  return str;
}

/* File.expand_path(path, dir = nil) */
static VALUE rb_xpath(int argc, VALUE *argv, VALUE self) {
  VALUE path, dir;
  rb_scan_args(argc, argv, "11", &path, &dir);
  /* read_path checks for embedded NULs. Avoid rb_get_path's string copy
   * for the common one-argument call with a UTF-8 string. */
  if (!NIL_P(dir) || !RB_TYPE_P(path, T_STRING) || rb_enc_get(path) != rb_utf8_encoding())
    path = rb_get_path(path);
  if (!NIL_P(dir)) dir = rb_get_path(dir);
  if (!RSTRING_LEN(path) && !NIL_P(dir)) {
    path = dir;
    dir = Qnil;
  }
  if (!RSTRING_LEN(path)) return rb_dir_getwd();

  rb_encoding *encoding = rb_enc_get(path);
  path_buffer name, base, home;
  init_buffer(&name);
  init_buffer(&base);
  init_buffer(&home);
  read_path(&name, path);
  path_buffer *input = &name;

  if (name.data[0] == L'~') {
    input = expand_tilde(&name, &home);
  } else if (!NIL_P(dir) && RSTRING_LEN(dir) && !has_drive(name.data) && !is_unc(name.data)) {
    read_path(&base, dir);
    input = base.data[0] == L'~' ? expand_tilde(&base, &home) : &base;
    if (name.data[0] == L'\\') keep_root(input->data);
    append_path(input, name.data);
  }

  VALUE result = full_path(input->data);
  release_buffer(&home);
  release_buffer(&base);
  release_buffer(&name);
  if (encoding != rb_utf8_encoding()) {
    if (rb_enc_asciicompat(encoding) && rb_enc_str_asciionly_p(result))
      rb_enc_associate(result, encoding);
    else
      result = rb_str_encode(result, rb_enc_from_encoding(encoding), REPLACE_FLAGS, Qnil);
  }
  return result;
}

void Init_xpath(void) {
  rb_define_singleton_method(rb_cFile, "expand_path", rb_xpath, -1);
}
