# lib7zz.so — how it is built

`android/app/src/main/jniLibs/arm64-v8a/lib7zz.so` is the **official 7-Zip
26.00 console** (`7zz`, Alone2 target) cross-compiled for
`aarch64-linux-android`. It is the primary extractor; Apache Commons Compress
stays in `SevenZipServiceImpl` as the fallback.

```sh
# 1. source
curl -sL -o 7z.tar.xz https://www.7-zip.org/a/7z2600-src.tar.xz && tar xf 7z.tar.xz && cd 7zsrc
# 2. build (NDK clang, no asm) — note LIB2 override: bionic has no libpthread
NDK=$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin
cd CPP/7zip/Bundles/Alone2
make -j$(nproc) -f ../../cmpl_clang_arm64.mak USE_ASM= \
     CROSS_COMPILE=$NDK/aarch64-linux-android26- LIB2=-ldl
# 3. strip + place
$NDK/llvm-strip --strip-all -o lib7zz.so b/c_arm64/7zz
cp lib7zz.so  android/app/src/main/jniLibs/arm64-v8a/lib7zz.so
# 4. its C++ runtime also ships
$NDK/llvm-strip --strip-unneeded -o libc++_shared.so \
     $ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/lib/aarch64-linux-android/libc++_shared.so
cp libc++_shared.so android/app/src/main/jniLibs/arm64-v8a/
```

Pitfalls hit for real:
- `USE_ASM=1` (default in `var_clang_arm64.mak`) hands the `.S` file to the C
  compiler and fails — pass `USE_ASM=` on the command line.
- `CROSS_COMPILE` must be a **make argument**, not an env var — the makefile
  assigns it itself and would otherwise build an x86-64 binary.
- The link line adds `-lpthread`; bionic folds pthread into libc, so override
  `LIB2=-ldl`.
- 7zz needs `libc++_shared.so`; `SevenZipServiceImpl` sets
  `LD_LIBRARY_PATH=nativeLibraryDir` for the child process so it resolves.
