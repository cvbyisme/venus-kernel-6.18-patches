# venus-kernel-6.18-patches

MIT-licensed **patch pipeline** for the Xiaomi 11 (`venus`) Linux **6.18.65** kernel.

This repository contains **no kernel source**. Every build fetches a clean upstream tree,
applies the patches in `patches/`, builds it with the upstream build script, and packs the
result into an AnyKernel3 zip.

## Layout

```
.github/workflows/build-6.18-sukisu.yml   CI: fetch -> patch -> build -> package
patches/                                 *.patch, applied in filename order (git apply)
scripts/apply-patches.sh                 applies patches/ onto the fetched tree
scripts/make-ak3.sh                      packages Image.gz + *.ko into an AnyKernel3 zip
```

## Kernel source (clean template)

- repo: `cvbyisme/android_kernel_xiaomi_sm8350_venus` (fork of `hushangda/...`)
- branch: `6.18` (Linux 6.18.65, Android 17 / GKI hybrid, venus BSP)

## Build route

Uses the upstream `build_venus.sh` as-is, in the author's SukiSU route:

- toolchain: Android NDK r29 / clang 21.0.0 (`TOOLCHAIN_BIN`)
- `pahole` >= v1.27 (CI builds v1.30 from source when the distro package is older)
- `SUKISU_LKM_MODE=official`, `SUKISU_OFFICIAL_VARIANT=manager`
- config seed: `configs/venus_6.18.65_verified.config`, then
  `arch/arm64/configs/venus_sukisu_official.config` merged on top by the script
- targets: `Image.gz modules`; the official KO ABI is verified against the pinned profile

Trigger it from the Actions tab (`workflow_dispatch`) or by pushing to `patches/`,
`scripts/` or the workflow file. Artifacts: `Image.gz`, `Image`, the `*.ko` tarball, the
SukiSU verification report, and the AnyKernel3 zip.

## Adding a patch

1. Drop `NNNN-something.patch` into `patches/` (kernel-root relative, `-p1`).
2. Commit. CI re-runs and applies them in filename order.
3. Keep patches rebasable: no binaries, no whitespace noise.

## License

- Build scripts, workflow and docs in this repository: **MIT** (see `LICENSE`).
- The Linux kernel, its build scripts, and any patch touching kernel sources remain
  **GPL-2.0**; the fetched tree keeps its own `COPYING`/`LICENSE`. MIT here does not
  relicense kernel code.