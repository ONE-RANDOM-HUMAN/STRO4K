fn main() {
    if std::env::var("CARGO_FEATURE_ASM").is_ok() {
        let out_dir = std::env::var("OUT_DIR").unwrap();

        let required_avx512_features = [
            vec![],
            vec!["avx512f", "avx512bw", "avx512dq", "avx512vl"],
            vec!["avx512f", "avx512bw", "avx512dq", "avx512vl", "avx512vpopcntdq", "vaes"],
        ];

        let features = std::env::var("CARGO_CFG_TARGET_FEATURE").unwrap();
        let avx512 = required_avx512_features
            .into_iter()
            .rposition(|x| x.iter().all(|x| features.contains(x)))
            .unwrap();

        let status = std::process::Command::new("nasm")
            .args(["-f", "elf64"])
            .arg("-g")
            .args(["-F", "dwarf"])
            .args(["-d", "EXPORT_SYSV"])
            .args(["-d", "NUM_THREADS=1"])
            .args(["-d", &format!("AVX512={avx512}")])
            .arg("combined.asm")
            .args(["-o", &format!("{out_dir}/combined.o")])
            .current_dir("../stro4k/src")
            .status()
            .expect("failed to run nasm");

        assert_eq!(status.code(), Some(0));

        let manifest_path = std::env::var("CARGO_MANIFEST_DIR").unwrap();
        println!("cargo:rerun-if-changed={manifest_path}/../stro4k/src/combined.asm");
        println!("cargo:rerun-if-changed={manifest_path}/../stro4k/src/common.asm");
        println!("cargo:rerun-if-changed={manifest_path}/../stro4k/src/evaluate.asm");
        println!("cargo:rerun-if-changed={manifest_path}/../stro4k/src/game.asm");
        println!("cargo:rerun-if-changed={manifest_path}/../stro4k/src/movegen.asm");
        println!("cargo:rerun-if-changed={manifest_path}/../stro4k/src/search.asm");
        println!("cargo:rerun-if-changed={manifest_path}/../stro4k/src/uci.asm");

        println!("cargo:rustc-link-arg={out_dir}/combined.o");
    }
}
