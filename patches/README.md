# patches/

Every `*.patch` in this directory is applied to the freshly fetched kernel tree in
filename order by `scripts/apply-patches.sh` (`git apply`, falling back to `patch -p1`).

- Paths are kernel-root relative, so `a/arch/arm64/...` style diffs work with `-p1`.
- Prefix filenames with a sequence number, e.g. `0001-venus-...patch`.
- Empty directory = the pristine upstream tree is built unchanged (current state).
- Keep each patch small and rebasable; document the intent in the patch subject.
