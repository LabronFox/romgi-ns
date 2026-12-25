//! nszdec: keyless NSZ -> NSP decompressor (streaming, multithreaded zstd).
//!
//! Usage: nszdec <input.nsz> [output.nsp]
//! Prints "PROGRESS <0-100>" lines on stdout, "DONE <bytes>" at the end.

use std::env;
use std::path::{Path, PathBuf};
use std::process::ExitCode;

use nsz_rs::pipeline::decompress_nsz;
use nsz_rs::Error;

fn main() -> ExitCode {
    let args: Vec<String> = env::args().collect();
    if args.len() < 2 {
        eprintln!("usage: nszdec <input.nsz> [output.nsp]");
        return ExitCode::from(2);
    }
    let input = PathBuf::from(&args[1]);
    let output = if args.len() > 2 {
        PathBuf::from(&args[2])
    } else {
        input.with_extension("nsp")
    };
    if !input.is_file() {
        eprintln!("input not found: {}", input.display());
        return ExitCode::from(3);
    }
    let total = std::fs::metadata(&input).map(|m| m.len().max(1)).unwrap_or(1);
    let mut last: i64 = -1;
    let mut progress = |done: u64| {
        let pct = ((done.min(total) as u128 * 100) / total as u128) as i64;
        if pct != last {
            last = pct;
            println!("PROGRESS {pct}");
        }
    };
    // Keys are only needed to verify NCAs against the CNMT; decompression
    // itself is keyless (each NCZ carries its own AES-CTR key).
    let keys = || -> nsz_rs::Result<nsz_rs::keys::Keys> {
        Err(Error::MissingKey("prod.keys not supplied".to_string()))
    };
    match decompress_nsz(Path::new(&input), Path::new(&output), keys, false, false, false, &mut progress) {
        Ok(report) => {
            let out_len = std::fs::metadata(&output).map(|m| m.len()).unwrap_or(0);
            println!("DONE {out_len}");
            let _ = report;
            ExitCode::SUCCESS
        }
        Err(e) => {
            eprintln!("ERROR {e}");
            ExitCode::from(1)
        }
    }
}
