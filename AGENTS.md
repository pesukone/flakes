# flakes

Collection of independent Nix flakes. Each top-level directory is a standalone flake with its own `flake.nix` and `flake.lock`. There is **no root flake.nix** — commands must be run inside a subdirectory.

## Structure

- 40 independent flakes, one per directory
- Each has its own inputs, lockfile, and build — they don't share state
- Common inputs: `nixpkgs` (unpinned to latest), `flake-utils`
- Sources are imported with `flake = false`

## Commands

All commands run from within a flake's directory (e.g., `cd rpcs3 && ...`):

```
nix build .#<pkg>      # Build a specific package, creates ./result symlink
nix build .#default    # Build the default package
nix build .            # Same as above
nix flake show .       # List all outputs (packages, devShells, etc.)
nix flake update       # Update all input pins in flake.lock
nix develop .          # Enter devShell (if defined)
```

## Output conventions

- Most flakes expose `packages.default` as the primary output
- Many also set `flakedPkgs = pkgs` (for overlay consumption)
- Some define `devShell` for development environments
- A few use `writeShellApplication` as `packages.default` to wrap launch scripts (`sm`, `gta`, `openmw`)

## Notable deviations from the common pattern

| Flake | Quirk |
|---|---|
| `ctr` | No `nixpkgs` input — relies entirely on upstream `ctr-sdk` flake for packages |
| `uboot` | No `flake-utils`; targets `aarch64-linux` and `armv7l-linux` explicitly |
| `install-iso` | Uses `nixosConfigurations` and `images` outputs, not `eachDefaultSystem` |
| `sm` | Bundles local `sm/sm.ini` into derivation via `${self}/sm.ini` |
| `nvim` | Builds mini.nvim plugins via `buildLuarocksPackage` + `buildNeovimPlugin` |
| `opentie` | Applies local `opentie/add-new-include.patch` (flakes may carry local patch/data files next to `flake.nix`) |
| `radiance` | ROCm build via `symlinkJoin` env (`rocmEnv`); its former local no-offload-compress patch (keeping `rad_core`'s fat binaries uncompressed, which the AQL backend requires) was dropped on 2026-12-22 once upstream added `rad_hip_uncompressed()` for `rad_core` itself |
| `openmw` | Multi-stage: builds bullet3, mygui, collada-dom, osg as intermediates |
| `llama` | Complex ROCm/Vulkan/OpenVINO build; the Vulkan backend's configure-time Shaderc download (impossible in the sandboxed builder) is replaced by four pinned `*-src` inputs assembled into a `GGML_VULKAN_SHADERC_SOURCE_DIR` checkout; an eval-time check throws if upstream repins `sources.json` |
| `ace-step` | Python packages with `torchWithRocm`, `triton`, etc. |
| `gta` | Separate `-bin` and `-assets` packages, composed into `writeShellApplication` |
| `moss-music` | Source pinned to a PR head via `git+https://...?ref=refs/pull/9/head` (codeload tarballs truncate on this network); ROCm torch by `overrideScope`-ing python313Packages so `torch = torchWithRocm` everywhere; torchcodec filtered out of torchaudio's deps (no ROCm build; ffmpeg decode path) and its test suite disabled (`doCheck = false` — dataset tests need torchcodec); applies local `moss-music/tqdm-pin.patch` (PR pins `tqdm>=4.70.1`, which no nixpkgs revision ships yet); scope pins `mcp = mcp_1` (gradio 6.29 marks itself broken with mcp ≥ 2, which nixpkgs then refuses to evaluate); devShell's gradio skips its flaky pytest suite (`doCheck = false`) |

## Runtime data

Game/emulator launch wrappers expect game files under `~/roms/<game>/`: `sm` (`~/roms/sm`), `gta` (`~/roms/gta3`, `~/roms/gta-vc`), `openmw` (`--data ~/roms/morrowind/`), `dsda-doom` (`~/roms/doom`).

## Gotchas

- `.gitignore` only contains `result` — the symlink created by `nix build`
- No CI, tests, linting, or pre-commit hooks
- `nixpkgs` is unpinned (`github:nixos/nixpkgs` resolves to latest master) — exception: `kodi` pins a rev
- Untracked cruft exists (`*.orig`, stray logs, binaries); `.gitignore` only covers `result` — don't commit these
- When adding packages, follow the existing pattern: `rec { packages.<name> = ...; packages.default = packages.<name>; }`
