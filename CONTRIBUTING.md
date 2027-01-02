# Contributing to XeGfx

Thanks for looking. This is an experiment, so the most valuable things right now are test reports and careful review.

## Reports from other machines

This repository wants data from any Intel GPU, not only the laptop it is developed on. A failed test is as useful as a good one.

1. Use **Send report…** in the app, or run `bash tools/report.sh > report.txt`. It needs no `sudo`, changes nothing and leaves out serial numbers, UUIDs, MAC addresses and user names. Read it before you post it.
2. Open a [test report](https://github.com/rodgod-rr/XeGfx-intel-drivers/issues/new/choose) and paste it.

The kexts match only the fake device ID `ffff` by default, so they never take the GPU on a normal boot. To try another machine, either give the iGPU that `device-id` in a separate test EFI (what `g15/` does), or package with the real IDs: `XEGFX_IDS="a7a0" bash g15/empacotar.sh`. The panel and the core still start only with the boot argument `xegfxboot=1`.

The release zip has the GuC of every family from Tiger to Arrow Lake. When you build it yourself, `g15/compilar/fontes.sh` fetches them from linux-firmware (`i915/`). What is missing when `tools/link.sh` runs is skipped without an error, and the GuC then does not load.

## Testing on your machine

What helps most is a release tried on a GPU or a laptop that is not in the [list](README.md#which-gpus), and each new version on the ones that are.

1. Start from a separate test EFI on a USB stick, with the app or by hand: [docs/APP.md](docs/APP.md), [docs/INSTALL.md](docs/INSTALL.md). Your normal EFI stays as it is.
2. Try sleep, brightness, video and an external screen, if you have one. Say what you did not try.
3. If it fails, start again without the stick and send the report from there: it says how far the last start got.

If the GPU does not start at all, the stages can be run by hand. Stage 2 only reads registers. Start without `xegfxboot=1`, then `sudo kmutil load -b org.watchthelight.XeGfx` and `sudo sysctl debug.xegfx_stage=2`, and send the output of `ioreg -l -w0 -r -c XeGfxResident` and `sysctl -b debug.xegfx_log`. From stage 4 on, i915 runs on your GPU: save your work first.

## Code

- Public KPIs only. Anything the kext calls must come from a library it declares, never `com.apple.kpi.private`. `tools/link.sh` checks this.
- No new kernel-symbol shadows. If `tools/shadow_check.py` fails, add the name to `shim/include/xg_bsdnames.h` instead of allow-listing it.
- No GPL-only code. drm-kmod and Linux are mixed MIT, BSD and GPL. The shipping build refuses GPL-only sources and headers. If you need one of those files, write a replacement or take one with a compatible licence, and say where it came from.
- Keep the drm-kmod and LinuxKPI sources unchanged where possible. Fix things in the shim; if a third-party file must change, prefer an overlay file to a patch.
- Comments say why, briefly. History belongs in commit messages.
- Small commits, lowercase subject lines.

## Where to send changes

Send everything here, as pull requests against `main`: the core kext and shim, the display, accelerator and AGDC kexts, the Metal plugin, the shader translator, the installer and the documents.

Open an issue first for anything larger than a fix, so we do not duplicate work. Split large work into small pull requests, one topic each. Say what you tested, on which GPU ID and macOS build, and what you did not test. A new feature that touches the display or the kernel starts behind a boot argument that is off by default.

Each folder keeps its own licence, listed in [NOTICE](NOTICE). Your change comes in under the licence of the folder it touches.

## Questions

Open an issue.
