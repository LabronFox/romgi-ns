# nszdec — how libnszdec.so is built

`android/app/src/main/jniLibs/arm64-v8a/libnszdec.so` is a stripped aarch64 Rust
binary that decompresses `.nsz` to `.nsp` on the device. It is a thin CLI around
the `nsz-rs` crate from [oxyROMon](https://github.com/alucryd/oxyromon)
(`crates/nsz-rs`, MIT) — streaming zstd, multi-threaded, keyless (each NCZ
carries its own AES-CTR key).

Rebuild:

```sh
git clone --depth 1 https://github.com/alucryd/oxyromon /tmp/oxyromon
cp -r /tmp/oxyromon/crates/nsz-rs /tmp/nszdec
cp tools/nszdec/main.rs /tmp/nszdec/src/main.rs   # replaces src/bin/nszrs
# drop the [[bin]]/cli feature block and the test-support dev-dependency from
# Cargo.toml, add instead:
#   [[bin]]
#   name = "nszdec"
#   path = "src/main.rs"
rustup target add aarch64-linux-android
NDK=$ANDROID_HOME/ndk/28.2.13676358/toolchains/llvm/prebuilt/linux-x86_64/bin
CC_aarch64_linux_android=$NDK/aarch64-linux-android26-clang \
AR_aarch64_linux_android=$NDK/llvm-ar \
  cargo build --release --target aarch64-linux-android --bin nszdec
$NDK/llvm-strip --strip-all -o android/app/src/main/jniLibs/arm64-v8a/libnszdec.so \
  /tmp/nszdec/target/aarch64-linux-android/release/nszdec
```

The binary lives in `jniLibs` so Gradle packages it as a native lib and
`useLegacyPackaging = true` extracts it to `nativeLibraryDir`, where Android
lets the app execute it. `NszConverter.kt` runs it, parses `PROGRESS <n>` /
`DONE <bytes>` / `ERROR <msg>` lines and reports progress to Dart over the
`com.caprado.romgi/nsz` method channel.
