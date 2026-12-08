# AGENTS.md

Operational knowledge base for a Xiaomi Redmi AX5400 (RA74) running OpenWrt
on an **ESMT NAND**. This is not a software repo — it documents a device.
Most work happens on the router via SSH, not in this tree.

## The one rule that cannot be broken

**Never flash or sysupgrade this router with an unverified official OpenWrt
image.** The device has ESMT NAND (OOB 64); OpenWrt hardcodes
`nand-ecc-strength=8` (openwrt/openwrt#26663). Official images brick it —
`sysupgrade` reports success, then it boot loops. Every image is
ECC-patched first AND each upgrade starts by re-checking whether the
upstream bug is actually fixed before re-applying the workaround — see
`docs/firmware-upgrade.md` §1 and §6 (never LuCI's flash dialog or
attended sysupgrade).

## Read these before acting

- `docs/esmt-ecc-bug.md` — the brick bug, NAND detection, image patching
  (with verification hashes), partition layout
- `docs/flash-procedure.md` — full flash runbook + brick recovery
  (U-Boot: hold Reset + power ~20 s; write to slot 0 at 0xA80000)
- `docs/firmware-upgrade.md` — the ONLY safe way to upgrade firmware
  (build main → ECC patch + structural verification →
  `sysupgrade -F` keep-settings)
- `docs/post-flash-restore.md` — ordered runbook for EVERYTHING a flash
  wipes (root password, WAN check, flow offloading, netcheck-led, config,
  packages); covers both upgrade and fresh install paths; restore values
  are inlined there (single source — the router itself is the live truth)
- `docs/apk-tunnel.md` — installing packages without WAN internet

Hardware facts live in the README. TODOs live in the README.

## Docs policy (keep the repo lean)

- **Edit the existing doc for the topic; do not create a new one.** One
  doc per topic: hardware facts and TODOs → `README.md`; bugs → their
  `*-bug.md`; flash/upgrade/restore → the three runbooks (restore values
  inline in `post-flash-restore.md`, NOT a state doc); releases →
  `release-policy.md`; tooling → `tooling.md`. New .md files need a
  reason that none of these fit. Never create a "current state" prose
  doc: state is read from the router (`ubus call system board`,
  `uci export`, `apk list`) and from the build tree (next bullet), not
  transcribed — transcribed state drifts.
- The OpenWrt build tree is `~/Projects/openwrt` (outside this repo,
  never pushed): main as pinned in `build/openwrt-base` plus the commits
  exported in `build/patches/` (possibly none). Describe it only by that
  rule — verify with `just tree-check`, never transcribe hashes. Never
  `git pull`/`reset` it: a built image or Tested-by is only valid for
  its exact tree state; bumping main is a deliberate re-apply +
  re-verify procedure (`docs/firmware-upgrade.md` §2). The CI workflow
  rebuilds this exact state from the `build/` manifest (base + patches +
  feed + config); `just check` refuses drift between the tree and the
  manifest.
- **Raw evidence does not get a doc**: it goes in `logs/` as text, with
  the distilled conclusions edited into the relevant `docs/` page.
- **Nothing is "historical record" by default**: once content is
  duplicated elsewhere (posted upstream, in release notes, in `logs/`),
  delete the local copy instead of archiving it.
- **Docs die with their bug/workaround**: when a workaround is removed,
  its doc sections/scripts go in the same change.
- No per-event writeups (flash logs, test narratives as separate files),
  no drafts kept after their purpose is served.

## Anti-drift rules (apply to every change)

Drift here is prose that claims something the device, the tree or the
code no longer does. The repo must stay checkable, so:

- **Never transcribe readable state.** Versions, commit counts, "currently
  none/two", revisions, package lists and file sizes come from a command
  or a file, not from prose. Write the rule + the command instead
  (`just tree-check`, `ubus call system board`, `apk list`). The one
  allowed snapshot is an external bug status with its check date
  ("open, last checked YYYY-MM-DD"), and §1/§6 of
  `docs/firmware-upgrade.md` is where it lives.
- **One source per fact.** Restore values live in
  `post-flash-restore.md`; release rules in `release-policy.md`; hardware
  in `README.md`; bug analysis in `esmt-ecc-bug.md`. AGENTS.md and README
  summarize and link, never duplicate.
- **Change the workaround and its paperwork in the same commit.** Removing
  or adding a fix means sweeping its name everywhere before committing:
  `grep -rn '<name>'` across docs, tools, `.github/`, `justfile` and
  `build/`, plus the doc/scripts it owns. A dangling reference is a bug.
- **Re-check upstream before carrying a patch into another release.** For
  every workaround/patch still applied, check upstream first (issue/commit
  state against the pinned base); if the fix landed, drop the patch and its
  docs/scripts in the same change instead of rebuilding around it. This is
  a manual/local decision — the GitHub Actions workflow only builds the
  pinned `build/` manifest and does not decide whether a workaround is
  still needed.
- **Make count-dependent code dynamic.** `build/patches/` may hold zero,
  one or many patches; `tools/checks/build-manifest-check.sh`,
  `tools/notes.sh` and the CI workflow must handle the current count
  (zero included), never a hardcoded "two".
- **Bumping main is a manifest change.** After fetch/reset/re-apply in
  `~/Projects/openwrt`, regenerate `build/` (base sha, patch exports,
  `scripts/diffconfig.sh`, feed pins) and let `just check` prove the
  manifest equals the tree. CI rebuilds exactly that manifest.
- **Docs describe the current procedure, not its history.** "Was
  deleted", "since <date> we migrated" and similar narratives go away
  unless the rationale is still a live decision. Keep the decision, drop
  the diary.
- **Finish with the gates.** `just check` (links, doc coverage, manifest,
  shell syntax) must pass before every commit; the pre-commit hook runs
  it. A new doc needs a link from README/AGENTS, or it is dead.

## Release policy (backup of binaries)

Binaries never go into git, but the current firmware image and the stock
ROM are archived in GitHub Releases (visibility criterion below), so a
dead PC never strands the device. Full runbook — taxonomy, per-upgrade
decision matrix (ECC patch; the WAN PHY fix is upstream since 6.18.65),
release creation commands and notes template — lives in
**`docs/release-policy.md`**. Summary:

- `stock-backup-*` — the pre-flash NAND dump. Never published (it carries
  device-unique `bdata`/`0ART`); local copies in `backups/` + `dist/`
  (sha256 in `MANIFEST.sha256`). Return-to-stock needs only the web ROM
  (`flash-procedure.md` "Returning to stock"). Never publish it, never
  re-dump.
- `stock` — the archived official Xiaomi ROM, vanilla (current version
  and MD5 in the notes). No device-unique data; fine at any visibility.
  Mutable: replaced when the ROM version changes.
- `openwrt-<rev>` — ONE firmware release per successful upgrade or CI
  build, append-only (created once, never updated: the Bazzite/ublue
  model); revision, sha256 and workaround status (applied/dropped and
  why) in the notes. GitHub marks the newest "Latest" and
  `releases/latest` is the stable download pointer. `just release` and
  the CI workflow publish it via `tools/publish-release.sh`.
- Visibility: any release is publishable as long as no asset carries
  device-identifying or credential data (criterion re-checked at every
  release; `stock` and the firmware assets are clean). The
  stock dump is NEVER published at any visibility: it stays local
  (`backups/` + `dist/`).
- Rationale: the ECC workaround is re-evaluated at each upgrade, but
  while #26663 persists the images themselves are device-specific
  artifacts — keep the last known good one downloadable under the
  stable `openwrt` tag.

## Environment gotchas (host PC)

- All toolchain work runs in the ephemeral tooling container via `just`
  (the justfile dispatcher routes through `podman compose run --rm
  tooling`, built from this repo's `Containerfile`; docs/tooling.md).
  The host provides only just + podman + ssh. NEVER use host python for
  repo tooling — it is too new.
- No passwordless sudo on the host, and the tooling container runs
  rootless (`user: 0:0` maps to the unprivileged host user): neither can
  gain real host privileges. Anything needing host root: hand it to the
  owner to run.
- The host firewall blocks router→PC connections. Package installs on the
  router without WAN go through an SSH reverse tunnel — see
  `docs/apk-tunnel.md` for the pattern and the stale-proxy gotcha.
- For non-trivial remote commands, write a script file, `scp` it
  to the router, then execute it. Nested just→bash→ssh quoting
  corrupts anything with spaces/special chars.
- **SSH auth order (mandatory)**: try passwordless key auth FIRST —
  `ssh -o BatchMode=yes root@192.168.0.1` (the host PC's
  `~/.ssh/id_ed25519` is installed in the router's
  `/etc/dropbear/authorized_keys`). If that fails (e.g. right after a
  `-n` flash — see `post-flash-restore.md` step 1), ASK THE OWNER to
  choose one of: (a) register the public key on the router themselves
  (snippet in `post-flash-restore.md` step 1 — owner's hands only), or
  (b) provide the root password for you to use transiently with
  `sshpass -p`. NEVER install or modify authorized_keys yourself — key
  registration is the owner's action; with the password you proceed
  with the work, you do not register the key. And NEVER write the
  password into files, scripts, shell commands, docs or logs; it exists
  only in the owner's password manager and in memory for the duration
  of the step.

## Hard verification values (stable)

- Patched DTB: `crc32 0xc0eb1050`,
  `sha1 8eef57820bf27220c4e1bddfcf84a4f974a96094`
- A correct image patch changes exactly 25 bytes
- Healthy boot: `dmesg | grep -ci "ecc error"` returns 0
- `backups/` (137 MB NAND dump) and `firmware/` (30 MB) are gitignored
  on purpose — record sha256 + procedure in git, binaries live in
  GitHub Releases (see Release policy above)
