#!/usr/bin/env bash
set -euo pipefail

# Host-native runtime verification suite for patched GCC 16.2 libstdc++-v3 <filesystem>.
# Compiles patched fs_ops.cc and fs_dir.cc directly into object files with ESP8266
# macro overrides and links with -Wl,--wrap=* syscall/OOM interceptors.

TAG="esp-16.2.0_20261109"
CXX="${CXX:-g++}"
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORKDIR="$(mktemp -d "${RUNNER_TEMP:-/tmp}/test_fs_host.XXXXXX")"

cleanup() {
  if [[ "${KEEP_WORKDIR:-0}" != "1" ]]; then
    chmod -R u+rwx "$WORKDIR" 2>/dev/null || true
    rm -rf "$WORKDIR"
  fi
}
trap cleanup EXIT

GCC_WORK="$WORKDIR/gcc"
if [[ -n "${GCC_SRC_DIR:-}" && -d "${GCC_SRC_DIR}" ]]; then
  cp -a "$GCC_SRC_DIR" "$GCC_WORK"
else
  git clone --depth 1 --branch "$TAG" --filter=blob:none --sparse \
    https://github.com/espressif/gcc.git "$GCC_WORK"
  git -C "$GCC_WORK" sparse-checkout set libstdc++-v3
fi

for p in "$REPO_ROOT/patches/${TAG}"/*.patch; do
  echo "Applying patch: $p"
  git -C "$GCC_WORK" apply --check "$p"
  git -C "$GCC_WORK" apply "$p"
done

HOST_CCFG="$(printf '#include <bits/c++config.h>\n' | "$CXX" -x c++ -E -M - | tr -s ' \\\n\t' '\n' | grep -m1 '/bits/c++config\.h$')"
test -f "$HOST_CCFG"

STAGE_INC="$WORKDIR/stage_inc"
mkdir -p "$STAGE_INC/bits"

cat > "$STAGE_INC/bits/largefile-config.h" <<'EOF'
/* empty: LP64 x86_64 host */
EOF

cp "$HOST_CCFG" "$STAGE_INC/bits/c++config.h"
cat >> "$STAGE_INC/bits/c++config.h" <<'EOF'

/* ESP8266 disabled-macro parity overrides */
#undef _GLIBCXX_USE_CHMOD
#undef _GLIBCXX_USE_FCHMOD
#undef _GLIBCXX_USE_FCHMODAT
#undef _GLIBCXX_USE_CHDIR
#undef _GLIBCXX_USE_GETCWD
#undef _GLIBCXX_HAVE_SYS_STATVFS_H
#undef _GLIBCXX_USE_REALPATH
#undef _GLIBCXX_USE_COPY_FILE_RANGE
#undef _GLIBCXX_USE_SENDFILE
#undef _GLIBCXX_HAVE_OPENAT
#undef _GLIBCXX_HAVE_UNLINKAT
#undef _GLIBCXX_HAVE_FDOPENDIR
#undef _GLIBCXX_HAVE_DIRFD
EOF

cat > "$STAGE_INC/esp8266_macro_guards.h" <<'EOF'
#pragma once

#ifdef _GLIBCXX_USE_CHMOD
#error "_GLIBCXX_USE_CHMOD must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_USE_FCHMOD
#error "_GLIBCXX_USE_FCHMOD must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_USE_FCHMODAT
#error "_GLIBCXX_USE_FCHMODAT must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_USE_CHDIR
#error "_GLIBCXX_USE_CHDIR must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_USE_GETCWD
#error "_GLIBCXX_USE_GETCWD must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_HAVE_SYS_STATVFS_H
#error "_GLIBCXX_HAVE_SYS_STATVFS_H must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_USE_REALPATH
#error "_GLIBCXX_USE_REALPATH must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_USE_COPY_FILE_RANGE
#error "_GLIBCXX_USE_COPY_FILE_RANGE must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_USE_SENDFILE
#error "_GLIBCXX_USE_SENDFILE must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_HAVE_OPENAT
#error "_GLIBCXX_HAVE_OPENAT must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_HAVE_UNLINKAT
#error "_GLIBCXX_HAVE_UNLINKAT must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_HAVE_FDOPENDIR
#error "_GLIBCXX_HAVE_FDOPENDIR must be undefined for ESP8266 parity"
#endif
#ifdef _GLIBCXX_HAVE_DIRFD
#error "_GLIBCXX_HAVE_DIRFD must be undefined for ESP8266 parity"
#endif

#ifndef _GLIBCXX_HAVE_DIRENT_H
#error "_GLIBCXX_HAVE_DIRENT_H must be defined"
#endif
#ifndef _GLIBCXX_HAVE_SYS_STAT_H
#error "_GLIBCXX_HAVE_SYS_STAT_H must be defined"
#endif
#ifndef _GLIBCXX_HAVE_STRUCT_DIRENT_D_TYPE
#error "_GLIBCXX_HAVE_STRUCT_DIRENT_D_TYPE must be defined"
#endif
#ifndef _GLIBCXX_HAVE_UNISTD_H
#error "_GLIBCXX_HAVE_UNISTD_H must be defined"
#endif
#if !defined(_GLIBCXX_USE_MKDIR) || !_GLIBCXX_USE_MKDIR
#error "_GLIBCXX_USE_MKDIR must be defined and truthy"
#endif
EOF

cat > "$WORKDIR/host_fs_ops.cc" <<'EOF'
#include "fs_ops.cc"
#include "esp8266_macro_guards.h"
EOF

cat > "$WORKDIR/host_fs_dir.cc" <<'EOF'
#include "fs_dir.cc"
#include "esp8266_macro_guards.h"
EOF

cat > "$WORKDIR/test_fs_host.cpp" <<'EOF'
#include <cassert>
#include <cerrno>
#include <chrono>
#include <cstdarg>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <dirent.h>
#include <fcntl.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <sys/stat.h>
#include <system_error>
#include <unistd.h>
#include <vector>

#include "esp8266_macro_guards.h"

namespace fs = std::filesystem;

namespace {

// Zero-allocation state for -Wl,--wrap=* interceptors.
constexpr std::size_t kMaxTrackedDirs = 256;
DIR* g_open_dirs[kMaxTrackedDirs] = {};

std::size_t g_stat_calls = 0;
std::size_t g_lstat_calls = 0;
std::size_t g_opendir_calls = 0;
std::size_t g_readdir_calls = 0;
std::size_t g_closedir_calls = 0;
std::size_t g_open_calls = 0;
std::size_t g_unlink_calls = 0;
std::size_t g_rmdir_calls = 0;
std::size_t g_malloc_calls = 0;
std::size_t g_oom_512_triggered = 0;

std::size_t g_open_dir_count = 0;
std::size_t g_max_open_dir_count = 0;
std::size_t g_double_closedir_count = 0;
std::size_t g_unknown_closedir_count = 0;
std::size_t g_dir_limit_violations = 0;
std::size_t g_zero_dir_mutator_violations = 0;
std::size_t g_double_slash_violations = 0;

bool g_enforce_single_dir_invariant = false;
bool g_enforce_no_double_slash = false;
bool g_fake_littlefs_zero_inode = false;
bool g_force_dt_unknown = false;
bool g_fail_malloc_512 = false;
const char* g_fail_next_unlink_match = nullptr;
const char* g_fail_next_rmdir_match = nullptr;

void check_no_double_slash(const char* p) noexcept {
  if (g_enforce_no_double_slash && p != nullptr && std::strstr(p, "//") != nullptr) {
    ++g_double_slash_violations;
  }
}

void reset_call_counters() noexcept {
  g_stat_calls = 0;
  g_lstat_calls = 0;
  g_opendir_calls = 0;
  g_readdir_calls = 0;
  g_closedir_calls = 0;
  g_open_calls = 0;
  g_unlink_calls = 0;
  g_rmdir_calls = 0;
  g_malloc_calls = 0;
  g_oom_512_triggered = 0;
}

void reset_invariant_counters() noexcept {
  g_max_open_dir_count = g_open_dir_count;
  g_double_closedir_count = 0;
  g_unknown_closedir_count = 0;
  g_dir_limit_violations = 0;
  g_zero_dir_mutator_violations = 0;
  g_double_slash_violations = 0;
}

struct InvariantScope {
  bool check_single_dir;
  explicit InvariantScope(bool single_dir = true) noexcept
    : check_single_dir(single_dir) {
    assert(g_open_dir_count == 0);
    reset_invariant_counters();
    g_enforce_single_dir_invariant = check_single_dir;
    g_enforce_no_double_slash = true;
  }
  ~InvariantScope() noexcept {
    g_enforce_single_dir_invariant = false;
    g_enforce_no_double_slash = false;
    const bool ok = (g_open_dir_count == 0) &&
                    (g_double_closedir_count == 0) &&
                    (g_unknown_closedir_count == 0) &&
                    (g_double_slash_violations == 0) &&
                    (!check_single_dir ||
                     (g_max_open_dir_count <= 1 &&
                      g_dir_limit_violations == 0 &&
                      g_zero_dir_mutator_violations == 0));
    if (!ok) {
      std::fprintf(stderr,
                   "InvariantScope failed: open_dir_count=%zu max_open_dir_count=%zu "
                   "double_closedir=%zu unknown_closedir=%zu double_slash=%zu "
                   "dir_limit=%zu zero_dir_mutator=%zu check_single_dir=%d\n",
                   g_open_dir_count, g_max_open_dir_count,
                   g_double_closedir_count, g_unknown_closedir_count,
                   g_double_slash_violations, g_dir_limit_violations,
                   g_zero_dir_mutator_violations, check_single_dir ? 1 : 0);
    }
    assert(g_open_dir_count == 0);
    assert(g_double_closedir_count == 0);
    assert(g_unknown_closedir_count == 0);
    assert(g_double_slash_violations == 0);
    if (check_single_dir) {
      assert(g_max_open_dir_count <= 1);
      assert(g_dir_limit_violations == 0);
      assert(g_zero_dir_mutator_violations == 0);
    }
  }
  InvariantScope(const InvariantScope&) = delete;
  InvariantScope& operator=(const InvariantScope&) = delete;
};

} // namespace

extern "C" {

int __real_stat(const char* path, struct stat* buf);
int __real_lstat(const char* path, struct stat* buf);
DIR* __real_opendir(const char* name);
struct dirent* __real_readdir(DIR* dirp);
int __real_closedir(DIR* dirp);
int __real_open(const char* pathname, int flags, ...);
int __real_unlink(const char* pathname);
int __real_rmdir(const char* pathname);
void* __real_malloc(std::size_t size);

int __wrap_stat(const char* path, struct stat* buf) {
  ++g_stat_calls;
  check_no_double_slash(path);
  const int rc = __real_stat(path, buf);
  if (rc == 0 && g_fake_littlefs_zero_inode && buf != nullptr) {
    buf->st_dev = 0;
    buf->st_ino = 0;
  }
  return rc;
}

int __wrap_lstat(const char* path, struct stat* buf) {
  ++g_lstat_calls;
  check_no_double_slash(path);
  const int rc = __real_lstat(path, buf);
  if (rc == 0 && g_fake_littlefs_zero_inode && buf != nullptr) {
    buf->st_dev = 0;
    buf->st_ino = 0;
  }
  return rc;
}

DIR* __wrap_opendir(const char* name) {
  ++g_opendir_calls;
  check_no_double_slash(name);
  DIR* d = __real_opendir(name);
  if (d != nullptr) {
    bool stored = false;
    for (std::size_t i = 0; i < kMaxTrackedDirs; ++i) {
      if (g_open_dirs[i] == nullptr) {
        g_open_dirs[i] = d;
        stored = true;
        break;
      }
    }
    assert(stored);
    ++g_open_dir_count;
    if (g_open_dir_count > g_max_open_dir_count) {
      g_max_open_dir_count = g_open_dir_count;
    }
    if (g_enforce_single_dir_invariant && g_open_dir_count > 1) {
      ++g_dir_limit_violations;
    }
  }
  return d;
}

struct dirent* __wrap_readdir(DIR* dirp) {
  ++g_readdir_calls;
  struct dirent* ent = __real_readdir(dirp);
  if (ent != nullptr && g_force_dt_unknown) {
    ent->d_type = DT_UNKNOWN;
  }
  return ent;
}

int __wrap_closedir(DIR* dirp) {
  ++g_closedir_calls;
  if (dirp != nullptr) {
    bool found = false;
    for (std::size_t i = 0; i < kMaxTrackedDirs; ++i) {
      if (g_open_dirs[i] == dirp) {
        g_open_dirs[i] = nullptr;
        found = true;
        break;
      }
    }
    if (found) {
      --g_open_dir_count;
    } else {
      ++g_double_closedir_count;
      ++g_unknown_closedir_count;
    }
  }
  return __real_closedir(dirp);
}

int __wrap_open(const char* pathname, int flags, ...) {
  ++g_open_calls;
  if (g_enforce_single_dir_invariant && g_open_dir_count != 0) {
    ++g_zero_dir_mutator_violations;
  }
  check_no_double_slash(pathname);
  bool needs_mode = (flags & O_CREAT) != 0;
#ifdef O_TMPFILE
  if ((flags & O_TMPFILE) == O_TMPFILE) {
    needs_mode = true;
  }
#endif
  if (needs_mode) {
    va_list ap;
    va_start(ap, flags);
    const mode_t mode = static_cast<mode_t>(va_arg(ap, int));
    va_end(ap);
    return __real_open(pathname, flags, mode);
  }
  return __real_open(pathname, flags);
}

int __wrap_unlink(const char* pathname) {
  ++g_unlink_calls;
  if (g_enforce_single_dir_invariant && g_open_dir_count != 0) {
    ++g_zero_dir_mutator_violations;
  }
  check_no_double_slash(pathname);
  if (g_fail_next_unlink_match != nullptr && pathname != nullptr &&
      std::strstr(pathname, g_fail_next_unlink_match) != nullptr) {
    g_fail_next_unlink_match = nullptr;
    errno = EACCES;
    return -1;
  }
  return __real_unlink(pathname);
}

int __wrap_rmdir(const char* pathname) {
  ++g_rmdir_calls;
  if (g_enforce_single_dir_invariant && g_open_dir_count != 0) {
    ++g_zero_dir_mutator_violations;
  }
  check_no_double_slash(pathname);
  if (g_fail_next_rmdir_match != nullptr && pathname != nullptr &&
      std::strstr(pathname, g_fail_next_rmdir_match) != nullptr) {
    g_fail_next_rmdir_match = nullptr;
    errno = EACCES;
    return -1;
  }
  return __real_rmdir(pathname);
}

void* __wrap_malloc(std::size_t size) {
  ++g_malloc_calls;
  if (g_fail_malloc_512 && size == 512) {
    ++g_oom_512_triggered;
    errno = ENOMEM;
    return nullptr;
  }
  return __real_malloc(size);
}

} // extern "C"

namespace {

void write_bytes(const fs::path& p, std::size_t n, unsigned char seed) {
  if (p.has_parent_path()) {
    std::error_code ec;
    fs::create_directories(p.parent_path(), ec);
    assert(!ec);
  }
  std::ofstream out(p, std::ios::binary | std::ios::trunc);
  if (!out.is_open()) {
    const int err = errno;
    std::fprintf(stderr, "write_bytes: failed to open '%s': errno=%d (%s)\n",
                 p.c_str(), err, std::strerror(err));
    assert(out.is_open());
  }
  std::vector<char> buf(n);
  for (std::size_t i = 0; i < n; ++i) {
    buf[i] = static_cast<char>((seed + i * 31) & 0xff);
  }
  if (!buf.empty()) {
    out.write(buf.data(), static_cast<std::streamsize>(buf.size()));
  }
  out.close();
  assert(out.good());
}

std::string read_bytes(const fs::path& p) {
  std::ifstream in(p, std::ios::binary);
  if (!in.is_open()) {
    const int err = errno;
    std::fprintf(stderr, "read_bytes: failed to open '%s': errno=%d (%s)\n",
                 p.c_str(), err, std::strerror(err));
    assert(in.is_open());
  }
  return std::string(std::istreambuf_iterator<char>(in),
                     std::istreambuf_iterator<char>());
}

void make_symlink(const fs::path& target, const fs::path& link_path) {
  const int rc = ::symlink(target.c_str(), link_path.c_str());
  assert(rc == 0);
}

std::error_code dirty_ec() {
  return std::make_error_code(std::errc::invalid_argument);
}

struct TempRoot {
  fs::path root;
  TempRoot() {
    char tmpl[] = "/tmp/test_fs_host_XXXXXX";
    char* created = ::mkdtemp(tmpl);
    assert(created != nullptr);
    root = created;
  }
  ~TempRoot() {
    if (!root.empty()) {
      std::error_code ec;
      fs::remove_all(root, ec);
    }
  }
};

void run_startup_canary(const fs::path& root) {
  std::printf("[canary] Verifying -Wl,--wrap=* interceptors and ESP8266 getcwd parity...\n");
  const fs::path base = root / "canary";
  const fs::path src = base / "src";
  const fs::path dst = base / "dst";
  std::error_code ec;
  fs::create_directories(src, ec);
  assert(!ec);
  write_bytes(src / "file.bin", 128, 0x11);
  make_symlink(fs::path("file.bin"), src / "sym");

  reset_call_counters();
  {
    InvariantScope scope(true);
    fs::copy(src, dst, fs::copy_options::recursive | fs::copy_options::copy_symlinks, ec);
    assert(!ec);
    const auto removed = fs::remove_all(dst, ec);
    assert(!ec);
    assert(removed == 3);
  }

  assert(g_stat_calls > 0);
  assert(g_lstat_calls > 0);
  assert(g_opendir_calls > 0);
  assert(g_readdir_calls > 0);
  assert(g_closedir_calls > 0);
  assert(g_open_calls > 0);
  assert(g_unlink_calls > 0);
  assert(g_rmdir_calls > 0);
  assert(g_malloc_calls > 0);

  ec.clear();
  (void)fs::current_path(ec);
  assert(ec == std::errc::function_not_supported);

  fs::remove_all(base, ec);
  assert(!ec);
}

void test_group_1_copy(const fs::path& root) {
  std::printf("[group 1] Testing fs::copy...\n");
  const fs::path g = root / "g1_copy";
  std::error_code ec;
  fs::create_directories(g, ec);
  assert(!ec);

  // 1. Single file -> new file; single file -> existing dir (with and without trailing slash)
  write_bytes(g / "single.dat", 700, 0x22);
  {
    InvariantScope scope;
    ec = dirty_ec();
    fs::copy(g / "single.dat", g / "single_out.dat", fs::copy_options::none, ec);
    assert(!ec);
    assert(read_bytes(g / "single_out.dat") == read_bytes(g / "single.dat"));

    fs::create_directories(g / "into_dir", ec);
    assert(!ec);
    fs::copy(g / "single.dat", g / "into_dir", fs::copy_options::none, ec);
    assert(!ec);
    assert(read_bytes(g / "into_dir/single.dat") == read_bytes(g / "single.dat"));

    fs::create_directories(g / "into_dir_slash", ec);
    assert(!ec);
    fs::copy(g / "single.dat", fs::path((g / "into_dir_slash").string() + "/"),
             fs::copy_options::none, ec);
    assert(!ec);
    assert(read_bytes(g / "into_dir_slash/single.dat") == read_bytes(g / "single.dat"));
  }

  // 2. copy_options::none on directory (shallow: immediate regular files only, skips subdirs)
  const fs::path shallow_src = g / "shallow_src";
  write_bytes(shallow_src / "top1.txt", 10, 0x01);
  write_bytes(shallow_src / "top2.txt", 20, 0x02);
  write_bytes(shallow_src / "sub/nested.txt", 30, 0x03);
  fs::create_directories(shallow_src / "empty_sub", ec);
  assert(!ec);
  {
    InvariantScope scope;
    fs::copy(shallow_src, g / "shallow_dst", fs::copy_options::none, ec);
    assert(!ec);
    assert(fs::is_directory(g / "shallow_dst", ec));
    assert(read_bytes(g / "shallow_dst/top1.txt") == read_bytes(shallow_src / "top1.txt"));
    assert(read_bytes(g / "shallow_dst/top2.txt") == read_bytes(shallow_src / "top2.txt"));
    assert(!fs::exists(g / "shallow_dst/sub", ec));
    assert(!fs::exists(g / "shallow_dst/empty_sub", ec));
  }

  // 3. copy_options::overwrite_existing alone on directory -> no-op with ec cleared
  {
    InvariantScope scope;
    ec = dirty_ec();
    fs::copy(shallow_src, g / "noop_dir", fs::copy_options::overwrite_existing, ec);
    assert(!ec);
    assert(!fs::exists(g / "noop_dir", ec));
  }

  // 4. copy_options::recursive on depth-8 tree (empty dirs, 0 B, 512 B, 4097 B)
  const fs::path deep_src = g / "deep_src";
  fs::path cur = deep_src;
  for (int d = 1; d <= 8; ++d) {
    cur /= ("d" + std::to_string(d));
    fs::create_directories(cur, ec);
    assert(!ec);
    write_bytes(cur / "zero.bin", 0, 0);
    write_bytes(cur / "exact512.bin", 512, static_cast<unsigned char>(d));
    write_bytes(cur / "multi4097.bin", 4097, static_cast<unsigned char>(d + 50));
  }
  fs::create_directories(deep_src / "d1/empty_leaf", ec);
  assert(!ec);
  {
    InvariantScope scope;
    ec = dirty_ec();
    fs::copy(deep_src, g / "deep_dst", fs::copy_options::recursive, ec);
    assert(!ec);
  }
  cur = g / "deep_dst";
  for (int d = 1; d <= 8; ++d) {
    cur /= ("d" + std::to_string(d));
    assert(fs::is_directory(cur, ec));
    assert(fs::file_size(cur / "zero.bin", ec) == 0);
    assert(read_bytes(cur / "exact512.bin") ==
           read_bytes(deep_src / cur.lexically_relative(g / "deep_dst") / "exact512.bin"));
    assert(read_bytes(cur / "multi4097.bin") ==
           read_bytes(deep_src / cur.lexically_relative(g / "deep_dst") / "multi4097.bin"));
  }
  assert(fs::is_directory(g / "deep_dst/d1/empty_leaf", ec));

  // 5. copy_options::directories_only | recursive
  {
    InvariantScope scope;
    fs::copy(deep_src, g / "dirs_only",
             fs::copy_options::directories_only | fs::copy_options::recursive, ec);
    assert(!ec);
    assert(fs::is_directory(g / "dirs_only/d1/d2/d3/d4/d5/d6/d7/d8", ec));
    assert(!fs::exists(g / "dirs_only/d1/exact512.bin", ec));
  }

  // 6. Existing empty & non-empty dirs + empty dir -> existing dir with dirty ec
  fs::create_directories(g / "existing_empty", ec);
  fs::create_directories(g / "existing_nonempty", ec);
  write_bytes(g / "existing_nonempty/pre.txt", 5, 0x77);
  fs::create_directories(g / "empty_src", ec);
  assert(!ec);
  {
    InvariantScope scope;
    fs::copy(shallow_src, g / "existing_empty", fs::copy_options::recursive, ec);
    assert(!ec);
    assert(fs::exists(g / "existing_empty/sub/nested.txt", ec));

    fs::copy(shallow_src, g / "existing_nonempty", fs::copy_options::recursive, ec);
    assert(!ec);
    assert(fs::exists(g / "existing_nonempty/pre.txt", ec));
    assert(fs::exists(g / "existing_nonempty/sub/nested.txt", ec));

    ec = dirty_ec();
    fs::copy(g / "empty_src", g / "existing_empty", fs::copy_options::recursive, ec);
    assert(!ec);
  }

  // 7. Trailing slashes on src/ and dst/ (no // violations)
  {
    InvariantScope scope;
    fs::copy(fs::path(shallow_src.string() + "/"),
             fs::path((g / "trailing_dst").string() + "/"),
             fs::copy_options::recursive, ec);
    assert(!ec);
    assert(read_bytes(g / "trailing_dst/sub/nested.txt") ==
           read_bytes(shallow_src / "sub/nested.txt"));
  }

  // 8. Existing-file policies: none (file_exists), skip_existing, overwrite_existing, update_existing
  const fs::path pol_src = g / "pol_src.txt";
  const fs::path pol_dst = g / "pol_dst.txt";
  write_bytes(pol_src, 16, 0xaa);
  write_bytes(pol_dst, 16, 0xbb);
  {
    InvariantScope scope;
    fs::copy(pol_src, pol_dst, fs::copy_options::none, ec);
    assert(ec == std::errc::file_exists);
    assert(read_bytes(pol_dst) != read_bytes(pol_src));

    ec = dirty_ec();
    fs::copy(pol_src, pol_dst, fs::copy_options::skip_existing, ec);
    assert(!ec);
    assert(read_bytes(pol_dst) != read_bytes(pol_src));

    // update_existing when dst is newer -> keep dst
    const auto now = fs::file_time_type::clock::now();
    fs::last_write_time(pol_src, now - std::chrono::seconds(20), ec);
    assert(!ec);
    fs::last_write_time(pol_dst, now - std::chrono::seconds(5), ec);
    assert(!ec);
    fs::copy(pol_src, pol_dst, fs::copy_options::update_existing, ec);
    assert(!ec);
    assert(read_bytes(pol_dst) != read_bytes(pol_src));

    // update_existing when src is newer -> overwrite dst
    fs::last_write_time(pol_src, now, ec);
    assert(!ec);
    fs::copy(pol_src, pol_dst, fs::copy_options::update_existing, ec);
    assert(!ec);
    assert(read_bytes(pol_dst) == read_bytes(pol_src));

    // overwrite_existing
    write_bytes(pol_dst, 8, 0xcc);
    fs::copy(pol_src, pol_dst, fs::copy_options::overwrite_existing, ec);
    assert(!ec);
    assert(read_bytes(pol_dst) == read_bytes(pol_src));
  }

  // 9. Symlinks & hard links
  const fs::path link_src = g / "link_src";
  fs::create_directories(link_src / "target_dir", ec);
  write_bytes(link_src / "real.txt", 32, 0x33);
  make_symlink(fs::path("real.txt"), link_src / "sym_file");
  {
    InvariantScope scope;
    fs::copy(link_src / "sym_file", g / "skip_sym_out", fs::copy_options::skip_symlinks, ec);
    assert(!ec);
    assert(!fs::exists(fs::symlink_status(g / "skip_sym_out", ec)));

    fs::copy(link_src / "sym_file", g / "copy_sym_out", fs::copy_options::copy_symlinks, ec);
    assert(!ec);
    assert(fs::is_symlink(fs::symlink_status(g / "copy_sym_out", ec)));
    assert(fs::read_symlink(g / "copy_sym_out", ec) == fs::path("real.txt"));

    // copy_symlinks onto existing destination -> error
    fs::copy(link_src / "sym_file", g / "copy_sym_out", fs::copy_options::copy_symlinks, ec);
    assert(ec);

    // create_symlinks: file succeeds; directory -> is_a_directory
    fs::copy(link_src / "real.txt", g / "created_sym", fs::copy_options::create_symlinks, ec);
    assert(!ec);
    assert(fs::is_symlink(fs::symlink_status(g / "created_sym", ec)));

    fs::copy(link_src / "target_dir", g / "created_dir_sym", fs::copy_options::create_symlinks, ec);
    assert(ec == std::errc::is_a_directory);

    // create_hard_links: single file + inside recursive tree
    fs::copy(link_src / "real.txt", g / "hard_single", fs::copy_options::create_hard_links, ec);
    assert(!ec);
    assert(fs::equivalent(link_src / "real.txt", g / "hard_single", ec));
    assert(fs::hard_link_count(link_src / "real.txt", ec) == 2);

    fs::copy(shallow_src, g / "hard_tree",
             fs::copy_options::recursive | fs::copy_options::create_hard_links, ec);
    assert(!ec);
    assert(fs::equivalent(shallow_src / "sub/nested.txt", g / "hard_tree/sub/nested.txt", ec));
  }

  // 10. Simulated OOM on shared 512 B buffer -> tree copy completes byte-identically via 64 B fallback
  {
    InvariantScope scope;
    g_oom_512_triggered = 0;
    g_fail_malloc_512 = true;
    fs::copy(deep_src, g / "deep_oom", fs::copy_options::recursive, ec);
    g_fail_malloc_512 = false;
    assert(!ec);
    assert(g_oom_512_triggered > 0);
  }
  assert(read_bytes(g / "deep_oom/d1/d2/d3/d4/d5/d6/d7/d8/multi4097.bin") ==
         read_bytes(deep_src / "d1/d2/d3/d4/d5/d6/d7/d8/multi4097.bin"));

  // 11. Mid-tree failure (dir-over-file collision + chmod 0000 if non-root) -> ec set, 0 leaked DIR*
  fs::create_directories(g / "collide_src/sub", ec);
  write_bytes(g / "collide_src/sub/a.txt", 4, 0x10);
  fs::create_directories(g / "collide_dst", ec);
  write_bytes(g / "collide_dst/sub", 4, 0x20);
  {
    InvariantScope scope;
    fs::copy(g / "collide_src", g / "collide_dst", fs::copy_options::recursive, ec);
    assert(ec == std::errc::is_a_directory);
  }
  if (::geteuid() != 0) {
    const fs::path locked_dir = g / "perm_src/locked";
    fs::create_directories(locked_dir, ec);
    write_bytes(locked_dir / "secret.txt", 8, 0x55);
    struct ChmodRestoreGuard {
      fs::path p;
      bool active = false;
      ~ChmodRestoreGuard() {
        if (active) {
          if (::chmod(p.c_str(), 0755) != 0) {}
        }
      }
      void restore() {
        if (active) {
          assert(::chmod(p.c_str(), 0755) == 0);
          active = false;
        }
      }
    } chmod_guard{locked_dir, false};
    assert(::chmod(locked_dir.c_str(), 0000) == 0);
    chmod_guard.active = true;
    {
      InvariantScope scope;
      fs::copy(g / "perm_src", g / "perm_dst", fs::copy_options::recursive, ec);
      assert(ec);
    }
    chmod_guard.restore();
  }

  // 12. Error paths & LittleFS st_dev=0, st_ino=0 shim
  {
    InvariantScope scope;
    fs::copy(g / "does_not_exist", g / "err_out", fs::copy_options::none, ec);
    assert(ec == std::errc::no_such_file_or_directory);

    fs::copy(shallow_src, pol_dst, fs::copy_options::recursive, ec);
    assert(ec == std::errc::is_a_directory);

    fs::copy(pol_src, pol_src, fs::copy_options::overwrite_existing, ec);
    assert(ec == std::errc::file_exists);

    // LittleFS zero-inode equiv_files verification
    g_fake_littlefs_zero_inode = true;
    fs::copy(pol_src, fs::path(g.string() + "/./pol_src.txt"),
             fs::copy_options::overwrite_existing, ec);
    assert(ec == std::errc::file_exists);

    fs::copy(shallow_src, fs::path(shallow_src.string() + "/"),
             fs::copy_options::recursive, ec);
    assert(ec == std::errc::file_exists);

    fs::copy(shallow_src, g / "lfs_distinct_dst", fs::copy_options::recursive, ec);
    g_fake_littlefs_zero_inode = false;
    assert(!ec);
    assert(read_bytes(g / "lfs_distinct_dst/sub/nested.txt") ==
           read_bytes(shallow_src / "sub/nested.txt"));
  }

  // 13. Throwing overload
  {
    InvariantScope scope;
    bool threw = false;
    try {
      fs::copy(g / "does_not_exist", g / "err_throw", fs::copy_options::none);
    } catch (const fs::filesystem_error& e) {
      threw = true;
      assert(e.code() == std::errc::no_such_file_or_directory);
    }
    assert(threw);
  }
}

void test_group_2_remove_all(const fs::path& root) {
  std::printf("[group 2] Testing fs::remove_all...\n");
  const fs::path g = root / "g2_remove";
  std::error_code ec;
  fs::create_directories(g, ec);
  assert(!ec);

  // 1. Missing path -> 0, dirty ec cleared
  {
    InvariantScope scope;
    ec = dirty_ec();
    assert(fs::remove_all(g / "missing", ec) == 0);
    assert(!ec);
  }

  // 2. Non-directory prefix (/existing_file/child) -> ENOTDIR -> 0, dirty ec cleared
  write_bytes(g / "reg_file", 12, 0x44);
  {
    InvariantScope scope;
    ec = dirty_ec();
    assert(fs::remove_all(g / "reg_file/child", ec) == 0);
    assert(!ec);
  }

  // 3. Single file -> 1; empty dir -> 1
  fs::create_directories(g / "empty_dir", ec);
  assert(!ec);
  {
    InvariantScope scope;
    ec = dirty_ec();
    assert(fs::remove_all(g / "reg_file", ec) == 1);
    assert(!ec);
    assert(!fs::exists(g / "reg_file", ec));

    ec = dirty_ec();
    assert(fs::remove_all(g / "empty_dir", ec) == 1);
    assert(!ec);
    assert(!fs::exists(g / "empty_dir", ec));
  }

  // 4. Symlink to directory -> returns 1, target dir & contents remain intact
  fs::create_directories(g / "target_dir", ec);
  write_bytes(g / "target_dir/keep.txt", 24, 0x55);
  make_symlink(g / "target_dir", g / "sym_to_dir");
  {
    InvariantScope scope;
    ec = dirty_ec();
    assert(fs::remove_all(g / "sym_to_dir", ec) == 1);
    assert(!ec);
    assert(!fs::exists(fs::symlink_status(g / "sym_to_dir", ec)));
    assert(fs::exists(g / "target_dir/keep.txt", ec));
  }

  // 5. Broken/dangling symlink -> returns 1
  make_symlink(g / "nonexistent_target", g / "dangling_sym");
  {
    InvariantScope scope;
    ec = dirty_ec();
    assert(fs::remove_all(g / "dangling_sym", ec) == 1);
    assert(!ec);
    assert(!fs::exists(fs::symlink_status(g / "dangling_sym", ec)));
  }

  // 6. Deep depth-8 tree -> exact count N + M + 1
  const fs::path deep = g / "deep_rm";
  fs::path cur = deep;
  std::uintmax_t expected_count = 1; // deep root itself
  for (int d = 1; d <= 8; ++d) {
    cur /= ("lvl" + std::to_string(d));
    fs::create_directories(cur, ec);
    assert(!ec);
    ++expected_count;
    write_bytes(cur / "a.txt", 16, static_cast<unsigned char>(d));
    write_bytes(cur / "b.txt", 32, static_cast<unsigned char>(d + 10));
    expected_count += 2;
  }
  {
    InvariantScope scope;
    ec = dirty_ec();
    const auto removed = fs::remove_all(deep, ec);
    assert(!ec);
    assert(removed == expected_count);
    assert(!fs::exists(deep, ec));
  }

  // 7. DT_UNKNOWN forced via -Wl,--wrap=readdir (files, subdirs, symlink-to-dir)
  const fs::path dt_tree = g / "dt_unknown_tree";
  fs::create_directories(dt_tree / "sub", ec);
  write_bytes(dt_tree / "root.txt", 10, 0x11);
  write_bytes(dt_tree / "sub/leaf.txt", 10, 0x22);
  make_symlink(g / "target_dir", dt_tree / "sub/sym_dir");
  {
    InvariantScope scope;
    g_force_dt_unknown = true;
    const auto removed = fs::remove_all(dt_tree, ec);
    g_force_dt_unknown = false;
    assert(!ec);
    assert(removed == 5); // dt_unknown_tree, root.txt, sub, leaf.txt, sym_dir
    assert(!fs::exists(dt_tree, ec));
    assert(fs::exists(g / "target_dir/keep.txt", ec));
  }

  // 8. Mid-tree failure (unlink & rmdir wrapper fault injection) + throwing overload
  const fs::path fail_tree = g / "fail_rm";
  fs::create_directories(fail_tree / "sub", ec);
  write_bytes(fail_tree / "sub/victim.txt", 8, 0x66);
  {
    InvariantScope scope;
    g_fail_next_unlink_match = "victim.txt";
    assert(fs::remove_all(fail_tree, ec) == static_cast<std::uintmax_t>(-1));
    assert(ec == std::errc::permission_denied);

    g_fail_next_rmdir_match = "fail_rm/sub";
    assert(fs::remove_all(fail_tree, ec) == static_cast<std::uintmax_t>(-1));
    assert(ec == std::errc::permission_denied);

    bool threw = false;
    g_fail_next_rmdir_match = "fail_rm";
    try {
      (void)fs::remove_all(fail_tree);
    } catch (const fs::filesystem_error& e) {
      threw = true;
      assert(e.path1() == fail_tree);
      assert(e.path2().empty());
    }
    assert(threw);
  }
}

void test_group_3_copy_file(const fs::path& root) {
  std::printf("[group 3] Testing fs::copy_file / do_copy_file...\n");
  const fs::path g = root / "g3_copy_file";
  std::error_code ec;
  fs::create_directories(g, ec);
  assert(!ec);

  const std::size_t sizes[] = {0, 1, 512, 4097};
  for (std::size_t sz : sizes) {
    const fs::path s = g / ("src_" + std::to_string(sz));
    const fs::path d = g / ("dst_" + std::to_string(sz));
    write_bytes(s, sz, static_cast<unsigned char>(sz & 0xff));
    InvariantScope scope;
    assert(fs::copy_file(s, d, fs::copy_options::none, ec));
    assert(!ec);
    assert(::access(d.c_str(), R_OK) == 0);
    assert(read_bytes(d) == read_bytes(s));
  }

  // Simulated OOM on 512 B allocation -> 64 B stack fallback
  for (std::size_t sz : {std::size_t{0}, std::size_t{512}, std::size_t{4097}}) {
    const fs::path s = g / ("src_" + std::to_string(sz));
    const fs::path d = g / ("oom_" + std::to_string(sz));
    InvariantScope scope;
    g_oom_512_triggered = 0;
    g_fail_malloc_512 = true;
    const bool ok = fs::copy_file(s, d, fs::copy_options::overwrite_existing, ec);
    g_fail_malloc_512 = false;
    assert(ok);
    assert(!ec);
    assert(::access(d.c_str(), R_OK) == 0);
    assert(g_oom_512_triggered > 0);
    assert(read_bytes(d) == read_bytes(s));
  }

  // Policies & errors
  const fs::path s = g / "src_512";
  const fs::path d = g / "dst_512";
  write_bytes(d, 10, 0x99);
  assert(!fs::copy_file(s, d, fs::copy_options::none, ec));
  assert(ec == std::errc::file_exists);

  ec = dirty_ec();
  assert(!fs::copy_file(s, d, fs::copy_options::skip_existing, ec));
  assert(!ec);
  assert(read_bytes(d).size() == 10);

  const auto now = fs::file_time_type::clock::now();
  fs::last_write_time(s, now - std::chrono::seconds(20), ec);
  fs::last_write_time(d, now - std::chrono::seconds(5), ec);
  assert(!fs::copy_file(s, d, fs::copy_options::update_existing, ec));
  assert(!ec);
  assert(read_bytes(d).size() == 10);

  fs::last_write_time(s, now, ec);
  assert(fs::copy_file(s, d, fs::copy_options::update_existing, ec));
  assert(!ec);
  assert(read_bytes(d) == read_bytes(s));

  assert(!fs::copy_file(g / "missing", d, fs::copy_options::overwrite_existing, ec));
  assert(ec == std::errc::no_such_file_or_directory);

  bool threw = false;
  try {
    (void)fs::copy_file(g / "missing", d);
  } catch (const fs::filesystem_error& e) {
    threw = true;
    assert(e.code() == std::errc::no_such_file_or_directory);
  }
  assert(threw);
}

void test_group_4_create_directories(const fs::path& root) {
  std::printf("[group 4] Testing fs::create_directories...\n");
  const fs::path g = root / "g4_mkdirs";
  std::error_code ec;
  fs::create_directories(g, ec);
  assert(!ec);

  assert(fs::create_directories(g / "a/b/c/d/e", ec));
  assert(!ec);
  assert(fs::is_directory(g / "a/b/c/d/e", ec));

  assert(!fs::create_directories(g / "a/b/c/d/e", ec));
  assert(!ec);

  assert(fs::create_directories(fs::path((g / "t1/t2").string() + "/"), ec));
  assert(!ec);
  assert(fs::is_directory(g / "t1/t2", ec));

  assert(fs::create_directories(g / "x/./y/../z/w", ec));
  assert(!ec);
  assert(fs::is_directory(g / "x/z/w", ec));

  write_bytes(g / "blocker", 4, 0x01);
  assert(!fs::create_directories(g / "blocker/child", ec));
  assert(ec == std::errc::not_a_directory);

  bool threw = false;
  try {
    (void)fs::create_directories(g / "blocker/child");
  } catch (const fs::filesystem_error& e) {
    threw = true;
    assert(e.code() == std::errc::not_a_directory);
  }
  assert(threw);
}

void diag_ec_clear(const char* label, const std::error_code& ec) {
  if (ec) {
    std::fprintf(stderr, "%s: unexpected ec=%d (%s)\n",
                 label, ec.value(), ec.message().c_str());
  }
}

void diag_ec_expected(const char* label, const std::error_code& ec, std::errc expected) {
  if (ec != expected) {
    const std::error_code exp_ec = std::make_error_code(expected);
    std::fprintf(stderr, "%s: ec=%d (%s), expected=%d (%s)\n",
                 label, ec.value(), ec.message().c_str(),
                 exp_ec.value(), exp_ec.message().c_str());
  }
}

void test_group_5_canonical(const fs::path& root) {
  std::printf("[group 5] Testing fs::canonical & fs::weakly_canonical...\n");
  const fs::path g = root / "g5_canon";
  std::error_code ec;
  fs::create_directories(g / "d1/d2", ec);
  diag_ec_clear("g5 create_directories(d1/d2)", ec);
  assert(!ec);
  write_bytes(g / "d1/d2/file", 8, 0x12);
  make_symlink(fs::path("d1/d2/file"), g / "rel_link");
  make_symlink(g / "d1/d2/file", g / "abs_link");
  make_symlink(g / "loop_b", g / "loop_a");
  make_symlink(g / "loop_a", g / "loop_b");

  const fs::path expected_file = fs::canonical(g / "d1/d2/file", ec);
  diag_ec_clear("g5 canonical(d1/d2/file)", ec);
  assert(!ec);

  // . / .. and .. past /
  const fs::path dotdot_file = fs::canonical(g / "d1/./d2/../d2/file", ec);
  diag_ec_clear("g5 canonical(d1/./d2/../d2/file)", ec);
  if (dotdot_file != expected_file) {
    std::fprintf(stderr, "g5 canonical(d1/./d2/../d2/file): got='%s', expected='%s'\n",
                 dotdot_file.c_str(), expected_file.c_str());
  }
  assert(dotdot_file == expected_file);
  assert(!ec);

  const fs::path root_norm = fs::canonical(fs::path("/../../.."), ec);
  diag_ec_clear("g5 canonical(/../../..)", ec);
  if (root_norm != fs::path("/")) {
    std::fprintf(stderr, "g5 canonical(/../../..): got='%s', expected='/'\n",
                 root_norm.c_str());
  }
  assert(root_norm == fs::path("/"));
  assert(!ec);

  // /regular_file/. -> not_a_directory
  (void)fs::canonical(g / "d1/d2/file/.", ec);
  diag_ec_expected("g5 canonical(d1/d2/file/.)", ec, std::errc::not_a_directory);
  assert(ec == std::errc::not_a_directory);

  // Multi-component relative & absolute symlinks (catches forward-vs-reverse vector bugs)
  const fs::path rel_canon = fs::canonical(g / "rel_link", ec);
  diag_ec_clear("g5 canonical(rel_link)", ec);
  if (rel_canon != expected_file) {
    std::fprintf(stderr, "g5 canonical(rel_link): got='%s', expected='%s'\n",
                 rel_canon.c_str(), expected_file.c_str());
  }
  assert(rel_canon == expected_file);
  assert(!ec);

  const fs::path abs_canon = fs::canonical(g / "abs_link", ec);
  diag_ec_clear("g5 canonical(abs_link)", ec);
  if (abs_canon != expected_file) {
    std::fprintf(stderr, "g5 canonical(abs_link): got='%s', expected='%s'\n",
                 abs_canon.c_str(), expected_file.c_str());
  }
  assert(abs_canon == expected_file);
  assert(!ec);

  // Symlink loop -> ELOOP
  (void)fs::canonical(g / "loop_a", ec);
  diag_ec_expected("g5 canonical(loop_a)", ec, std::errc::too_many_symbolic_link_levels);
  assert(ec == std::errc::too_many_symbolic_link_levels);

  // Missing path -> ENOENT
  (void)fs::canonical(g / "d1/missing", ec);
  diag_ec_expected("g5 canonical(d1/missing)", ec, std::errc::no_such_file_or_directory);
  assert(ec == std::errc::no_such_file_or_directory);

  // weakly_canonical with symlinks + .. + nonexistent tail
  make_symlink(fs::path("d1/d2"), g / "dir_link");
  const fs::path wk = fs::weakly_canonical(g / "dir_link/../d2/nonexistent/tail", ec);
  diag_ec_clear("g5 weakly_canonical(dir_link/../d2/nonexistent/tail)", ec);
  assert(!ec);
  const fs::path wk_expected = fs::canonical(g / "d1/d2", ec) / "nonexistent/tail";
  diag_ec_clear("g5 canonical(d1/d2) for weakly_canonical", ec);
  assert(!ec);
  if (wk != wk_expected) {
    std::fprintf(stderr, "g5 weakly_canonical mismatch: got='%s', expected='%s'\n",
                 wk.c_str(), wk_expected.c_str());
  }
  assert(wk == wk_expected);
}

void test_group_6_recursive_dir_iter(const fs::path& root) {
  std::printf("[group 6] Testing fs::recursive_directory_iterator...\n");
  const fs::path g = root / "g6_rdi";
  std::error_code ec;
  fs::path cur = g;
  std::size_t expected_entries = 0;
  for (int d = 1; d <= 12; ++d) {
    cur /= ("n" + std::to_string(d));
    fs::create_directories(cur, ec);
    diag_ec_clear("g6 create_directories(cur)", ec);
    assert(!ec);
    ++expected_entries;
    write_bytes(cur / "f.txt", 4, static_cast<unsigned char>(d));
    ++expected_entries;
  }
  fs::create_directories(g / "skip_me/inner", ec);
  diag_ec_clear("g6 create_directories(skip_me/inner)", ec);
  assert(!ec);
  write_bytes(g / "skip_me/inner/hidden.txt", 4, 0x77);
  expected_entries += 1; // skip_me itself when recursion disabled

  {
    InvariantScope scope(false);
    reset_call_counters();
    std::size_t seen = 0;
    bool saw_inner = false;
    for (fs::recursive_directory_iterator it(g, ec), end; !ec && it != end; it.increment(ec)) {
      ++seen;
      if (it->path().filename() == "skip_me") {
        it.disable_recursion_pending();
      }
      if (it->path().filename() == "inner" || it->path().filename() == "hidden.txt") {
        saw_inner = true;
      }
    }
    diag_ec_clear("g6 recursive_directory_iterator loop", ec);
    if (saw_inner || seen != expected_entries || g_opendir_calls == 0) {
      std::fprintf(stderr,
                   "g6 rdi mismatch: ec=%d (%s) saw_inner=%d seen=%zu expected=%zu opendir_calls=%zu\n",
                   ec.value(), ec.message().c_str(),
                   saw_inner ? 1 : 0, seen, expected_entries, g_opendir_calls);
    }
    assert(!ec);
    assert(!saw_inner);
    assert(seen == expected_entries);
    assert(g_opendir_calls > 0);
  }

  // Test pop()
  {
    InvariantScope scope(false);
    fs::recursive_directory_iterator it(g / "n1", ec), end;
    diag_ec_clear("g6 rdi(n1) init", ec);
    assert(!ec);
    bool popped = false;
    while (!ec && it != end) {
      if (it.depth() >= 3) {
        const int before = it.depth();
        it.pop(ec);
        diag_ec_clear("g6 rdi.pop", ec);
        assert(!ec);
        if (it != end && it.depth() >= before) {
          std::fprintf(stderr, "g6 rdi.pop depth check failed: after=%d before=%d\n",
                       it.depth(), before);
        }
        assert(it == end || it.depth() < before);
        popped = true;
        break;
      }
      it.increment(ec);
      diag_ec_clear("g6 rdi.increment", ec);
    }
    if (ec || !popped) {
      std::fprintf(stderr, "g6 pop loop failed: ec=%d (%s) popped=%d at_end=%d\n",
                   ec.value(), ec.message().c_str(),
                   popped ? 1 : 0, (it == end) ? 1 : 0);
    }
    assert(!ec);
    assert(popped);
  }
}

} // namespace

int main() {
  std::setvbuf(stdout, nullptr, _IONBF, 0);
  TempRoot temp;
  run_startup_canary(temp.root);
  test_group_1_copy(temp.root);
  test_group_2_remove_all(temp.root);
  test_group_3_copy_file(temp.root);
  test_group_4_create_directories(temp.root);
  test_group_5_canonical(temp.root);
  test_group_6_recursive_dir_iter(temp.root);
  std::printf("ALL host-native <filesystem> tests PASSED.\n");
  return 0;
}
EOF

"$CXX" -std=gnu++17 -O2 -g -U_FORTIFY_SOURCE \
  -I"$STAGE_INC" -I"$GCC_WORK/libstdc++-v3/src/c++17" \
  -c "$WORKDIR/host_fs_ops.cc" -o "$WORKDIR/host_fs_ops.o"

"$CXX" -std=gnu++17 -O2 -g -U_FORTIFY_SOURCE \
  -I"$STAGE_INC" -I"$GCC_WORK/libstdc++-v3/src/c++17" \
  -c "$WORKDIR/host_fs_dir.cc" -o "$WORKDIR/host_fs_dir.o"

"$CXX" -std=gnu++17 -O2 -g -Wall -Wextra -Werror -U_FORTIFY_SOURCE \
  -I"$STAGE_INC" \
  -c "$WORKDIR/test_fs_host.cpp" -o "$WORKDIR/test_fs_host.o"

"$CXX" "$WORKDIR/host_fs_ops.o" "$WORKDIR/host_fs_dir.o" "$WORKDIR/test_fs_host.o" \
  -Wl,--wrap=stat -Wl,--wrap=lstat \
  -Wl,--wrap=opendir -Wl,--wrap=readdir -Wl,--wrap=closedir \
  -Wl,--wrap=open -Wl,--wrap=unlink -Wl,--wrap=rmdir -Wl,--wrap=malloc \
  -o "$WORKDIR/test_fs_host"

"$WORKDIR/test_fs_host"
