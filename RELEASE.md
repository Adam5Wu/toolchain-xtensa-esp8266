# Release & Verification Process

All distributed binaries for `toolchain-xtensa-esp8266` are built exclusively on GitHub Actions (`ubuntu-latest`) with strict separation between ephemeral `dev` builds and signed-tag Draft Releases. Workstation builds are never uploaded to GitHub Releases.

## Two-Tier CI Workflows

| Workflow | Trigger | Permissions | Outputs & Gates |
| :--- | :--- | :--- | :--- |
| `.github/workflows/build-dev.yml` | `push` on `dev` (`patches/**`, `scripts/**`, `.github/workflows/**`, `package.json`) and `workflow_dispatch` | `contents: read` | Ephemeral `toolchain-windows-amd64` Actions artifact (`retention-days: 7`). No releases created or modified. |
| `.github/workflows/release.yml` | `push` of tag `v*` | `contents: write`, `id-token: write`, `attestations: write` | Draft GitHub Release (`draft: true`) with `.zip`, `.zip.sha256`, `esp8266-custom-multilib.tar.xz`, `esp8266-custom-multilib.tar.xz.sha256`, and SLSA OIDC provenance (`actions/attest-build-provenance`). |

Both entrypoints invoke `.github/workflows/_build.yml`, which:
1. Fetches and SHA-256-verifies upstream Espressif `esp-16.2.0_20261109` (`x86_64-linux-gnu` and `esp8266-multilib`).
2. Runs the parallel `test-fs-host` job (`scripts/test_fs_host.sh`), compiling patched `fs_ops.cc`/`fs_dir.cc` natively with ESP8266 macro parity and `-Wl,--wrap=*` syscall/OOM interceptors.
3. Builds all 8 `libstdc++-v3` variants (`{newlib, newlib-nano} x {rtti, no-rtti} x {exceptions, no-exceptions}`) in parallel via `scripts/build_libstdcxx_variant.sh`.
4. Builds patched `newlib-nano` (`libc_nano.a`) in parallel via `scripts/build_newlib_nano.sh`.
5. Asserts cross-variant byte-identical `bits/c++config.h` per RTTI slot, ensures regular files only (no symlinks), packs `esp8266-custom-multilib.tar.xz` deterministically, and assembles the pruned Windows x64 archive via `scripts/build_package.py`.

`release.yml` additionally checks out full history (`fetch-depth: 0`), enforces `git merge-base --is-ancestor "$GITHUB_SHA" origin/main` (rejecting stray tags on `dev`), and verifies `${GITHUB_REF_NAME#v}` matches `.version` in `package.json`.

## Pre-Packaging Audits Enforced in CI

### `libstdc++-v3` (`scripts/build_libstdcxx_variant.sh`)
- **`no-exceptions` unwind check**: zero `.eh_frame` and `.gcc_except_table` sections in both `libstdc++.a` and `libsupc++.a` (verified before and after `--strip-debug --enable-deterministic-archives`).
- **`atomicity.o` symbol check**: zero `class_type_info`, `__cxa_guard`, `__cxa_throw`, or `pthread_mutex` references; defines `T __atomic_compare_exchange_4` with zero `__esp8266_atomic_compare_exchange_4` symbol leakage.
- **`new_handler.o` symbol & section check**: zero `pthread_mutex`, `__cxa_guard`, `abort`, `_GLOBAL__sub_I_`, `_GLOBAL__sub_D_`, or `__gnu_cxx::__mutex` symbols and zero `.ctors`/`.dtors`/`.init_array`/`.fini_array` sections in both `libstdc++.a` and `libsupc++.a`; defines `std::nothrow`, `std::set_new_handler`, and `std::get_new_handler`.
- **Filesystem object check**: zero `chmod`, `basic_file`, `ZNSo`, `use_facet`, or `pthread_mutex` references in `(cow-)fs_{dir,ops,path}.o`; zero self-recursive relocations in `fs::copy` helpers (`(cow-)fs_ops.o`); zero `deque`/`Deque` symbols in `(cow-)fs_ops.o` and `(cow-)fs_dir.o`; zero `operator new`/`std::nothrow`/`new_handler` relocations in `do_copy_file*`; and Xtensa Call0 single-frame + call-chain stack bounds verified for both `-Os` and `-O2`.
- **`bits/c++config.h` ABI parity**: `_GLIBCXX_HAVE_ATOMIC_LOCK_POLICY` is `1`; `_GLIBCXX_USE_CHMOD`, `_GLIBCXX_USE_CHDIR`, `_GLIBCXX_USE_GETCWD`, and `_GLIBCXX_HAVE_SYS_STATVFS_H` are unset; strict allowlisted `diff -u` against stock `bits/c++config.h`.
- **C++23 smoke links**: compiles and links `-std=gnu++23 -Wl,--gc-sections` tests exercising `std::filesystem` (`path`, `directory_iterator`, `copy_file`, `remove_all`, `copy`, `create_directories`, `canonical`, `weakly_canonical`), `std::shared_ptr`, and `std::weak_ptr::lock()`, plus `smoke_nostring`, `smoke_shared`, `smoke_nothrow`, `smoke_nothrow_only`, `smoke_fs_ops`, `smoke_remove_all`, and `smoke_copy_file` (verifying `std::nothrow` strips `set_new_handler`/`get_new_handler`/`__new_handler` under `--gc-sections`, `fs_ops` symbols retain zero `fs_dir.o` sections and pull zero `recursive_directory_iterator`/`new_handler.o` objects, and zero unwanted locale/iostream/pthread/syscall objects are pulled).

### Host-Native Filesystem Tests (`scripts/test_fs_host.sh`)
- **ESP8266 macro parity**: stages overridden host `bits/c++config.h` + `bits/largefile-config.h` ahead of system headers with compile-time `#ifdef ... #error` guards proving ESP8266-disabled macros (`_GLIBCXX_USE_CHMOD`, `_GLIBCXX_USE_CHDIR`, `_GLIBCXX_USE_GETCWD`, `_GLIBCXX_HAVE_SYS_STATVFS_H`, `_GLIBCXX_USE_REALPATH`, `_GLIBCXX_USE_COPY_FILE_RANGE`, `_GLIBCXX_USE_SENDFILE`, `_GLIBCXX_HAVE_OPENAT`, `_GLIBCXX_HAVE_UNLINKAT`, `_GLIBCXX_HAVE_FDOPENDIR`, `_GLIBCXX_HAVE_DIRFD`, etc.) are undefined.
- **Syscall & OOM interceptor checks**: compiles patched `fs_ops.cc`/`fs_dir.cc` directly into `.o` and links with `-Wl,--wrap=*` (`stat`, `lstat`, `opendir`, `readdir`, `closedir`, `open`, `unlink`, `rmdir`, `malloc`), verifying a startup `--wrap` canary and `g_oom_512_triggered > 0` on every OOM test.
- **6 runtime test groups**: covers `fs::copy`, `fs::remove_all`, `fs::do_copy_file`/`copy_file`, `fs::create_directories`, `fs::canonical`/`weakly_canonical`, and `recursive_directory_iterator` (asserting open `DIR*` count `<= 1` during `copy`/`remove_all`, `0` during `rmdir`/`unlink`/`open`, `0` leaked `DIR*` handles on error, LittleFS zero-inode `equiv_files` parity, `DT_UNKNOWN` `lstat` fallback, and `ENOTDIR` not-found parity).

### `newlib-nano` (`scripts/build_newlib_nano.sh`)
- **Exact header parity**: `diff -u` against stock `newlib-nano/xtensa-esp-elf/include/newlib.h` must be empty.
- **Weak float hook**: `nano-vfprintf.o` and `nano-svfprintf.o` keep weak `_printf_float` and zero `_dtoa_r`/`__adddf3` references; `nano-vfprintf_i.o` defines `T _printf_float_disabled` with zero `_dtoa_r`/`__adddf3`/`_printf_float` references.
- **Flash size budget**: combined `.text` delta of `nano-vfprintf_i.o` + `nano-vfprintf.o` + `nano-svfprintf.o` vs. stock `libc_nano.a` must be `<= +350 B`.
- **Smoke links**: default link (`-Wl,--gc-sections`) links `_printf_float_disabled` without `_printf_float` or `_dtoa_r`; opt-in link (`-Wl,-u,_printf_float`) links `_printf_float` cleanly.

## Pre-Publish Draft Release Verification & Recovery

1. Open a Squash PR from `dev` to `main` after `build-dev.yml` passes; merge on GitHub.
2. Fast-forward local `main`, create an SSH-signed annotated tag matching `package.json` (`git tag -a v<version> -m v<version>`), push the tag, and reset `origin/dev` to `main`.
3. Wait for `release.yml` to create the Draft Release, then download and verify the exact CI-built assets:
   ```sh
   gh release download v<version> -R Adam5Wu/toolchain-xtensa-esp8266 -D ./draft-rc
   (cd ./draft-rc && sha256sum -c *.sha256)
   gh attestation verify ./draft-rc/toolchain-xtensa-esp8266-windows_amd64-<version>.zip -R Adam5Wu/toolchain-xtensa-esp8266
   gh attestation verify ./draft-rc/esp8266-custom-multilib.tar.xz -R Adam5Wu/toolchain-xtensa-esp8266
   ```
4. Validate firmware build, linker map, footprint, and hardware integration tests against the downloaded Draft Release archive.
5. Publish by metadata toggle only (never re-uploading local binaries):
   ```sh
   gh release edit v<version> -R Adam5Wu/toolchain-xtensa-esp8266 --draft=false
   ```
6. **Failed-draft recovery** (since `main` is protected against force-push and `release.yml` enforces `main` ancestry):
   - Delete the Draft Release (`gh release delete v<version> -R Adam5Wu/toolchain-xtensa-esp8266 --yes`) and delete the remote/local tag (`git push origin :refs/tags/v<version>` and `git tag -d v<version>`).
   - Fix the issue on `dev`, verify via `build-dev.yml`, open and merge a new `dev -> main` Squash PR, then re-tag the new `main` commit.

## GCC / Newlib Upgrade & Patch Rebase Checklist

When rebasing onto a newer Espressif crosstool-NG release:
1. Update `TAG`, `NEWLIB_TAG`, and pinned SHA-256 digests in `.github/workflows/_build.yml`, `scripts/build_libstdcxx_variant.sh`, `scripts/build_newlib_nano.sh`, and `scripts/build_package.py`.
2. Rebase `patches/<gcc-tag>/01-esp8266-atomicity.patch`, `02-esp8266-filesystem.patch`, `03-esp8266-shared-ptr.patch`, `04-esp8266-format-o2.patch`, and `05-esp8266-new-handler.patch` onto the new `espressif/gcc` tag, and `patches/newlib-<newlib-tag>/01-nano-vfprintf-int64-c99-float-placeholder.patch` onto the matching `espressif/newlib-esp32` tag.
3. Bump `"version"` in `package.json`, update `README.md` if upstream digests changed, and run `build-dev.yml` on `dev` to verify all §4.1 and §4.2 audits pass before cutting a release PR.
