# venus-kernel-6.18-patches

MIT-licensed **patch pipeline** for the Xiaomi 11 (`venus`) Linux **6.18.65** kernel.

This repository contains **no kernel source**. Every build fetches a clean upstream tree,
applies the patches in `patches/`, builds it with the upstream build script, and packs the
result into an AnyKernel3 zip.

## Layout

```
.github/workflows/build-6.18-finasu.yml   CI (default): fetch -> graft FinaSU -> build -> package
.github/workflows/build-6.18-sukisu.yml   CI (legacy): SukiSU official route via build_venus.sh
patches/                                 *.patch, applied in filename order (git apply)
scripts/apply-patches.sh                 applies patches/ onto the fetched tree
scripts/build-6.18-finasu.sh             grafts FinaSU into drivers/kernelsu and builds
scripts/make-ak3.sh                      packages Image.gz + *.ko into an AnyKernel3 zip
```

## Kernel source (clean template)

- repo: `C-L-Org/android_kernel_xiaomi_sm8350_venus` (fork of `hushangda/...`)
- branch: `6.18` (Linux 6.18.65, Android 17 / GKI hybrid, venus BSP)

## FinaSU route (build-6.18-finasu.yml)

FinaSU (`LyraVoid/FinaSU`, pinned by the `finasu_ref` input) is grafted at build time
into the fetched tree:

- `KernelSU/` is replaced by the FinaSU checkout; nothing is committed here.
- `drivers/kernelsu` is symlinked to `../KernelSU/kernel`. This tree already has
  `obj-$(CONFIG_KSU) += kernelsu/` (drivers/Makefile) and
  `source "drivers/kernelsu/Kconfig"` (drivers/Kconfig), so kbuild picks up FinaSU's
  Kconfig for `olddefconfig` and builds `kernelsu.ko` with the same CFI/BTF/objtool
  flags as the rest of the tree — no `CONFIG_KSU=n` workaround, no MODPOST relaxation.
- config seed stays `configs/venus_6.18.65_verified.config`; `KSU_MODE=lkm`
  (default) sets `CONFIG_KSU=m`, `KSU_MODE=builtin` sets `CONFIG_KSU=y`.
- one `make Image.gz modules` produces both the image and `drivers/kernelsu/kernelsu.ko`.
- outputs: `Image.gz`, `kernelsu.ko`, `venus-6.18-modules.tar.gz`, `kernel.config`,
  build logs and the AnyKernel3 zip (`venus-6.18-finasu-*`).

## Speed

Measured on the stock 4 vCPU / 16 GB GitHub runner (same tree, same config):

| route | build step | total |
| --- | --- | --- |
| SukiSU official (baseline, run 47853526076) | 19.5 min | 22.3 min |
- **FinaSU + ccache cold** (first run 48935652130, failed at modpost): 46 min build.
- **FinaSU, no ccache** (run 48949105965, failed at BTF): 26.8 min build.
- Targeted fixes for both failures are now in `main`; the next run will test the final route.

Lessons baked into the workflow:

- **ccache off by default.** 4 891 objects took 46 min with a cold ccache versus
  19.5 min without it (~2.4x slower per object: ccache preprocesses every miss, and
  the runner's disk is the bottleneck). It is a net win only for *warm* repeat builds,
  so it stays behind the `use_ccache` input — turn it on when iterating on the same
  tree several times in a row.
- **`LLVM_IAS=1`** (clang integrated assembler), matching the proven Venus pipeline.
- **One `make Image.gz modules` pass** with `KBUILD_MODPOST_WARN=1`, instead of the
  SukiSU route's `Image` pass with `CONFIG_KSU=n` plus a second `make M=` pass. The
  relaxation is validated: the build fails if any undefined-symbol warning comes from
  a module other than `drivers/kernelsu/kernelsu.ko`.
- **NDK r29 cached** (`~/.android-ndk-r29`) and the "build pahole v1.30 from source"
  step removed from this route — that pin only mattered for the official SukiSU KO ABI
  check, which FinaSU does not need.
- kernel and FinaSU checkouts stay `--depth 1 --single-branch`.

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