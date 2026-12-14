# flakes

Collection of independent Nix flakes. Each top-level directory is a standalone flake with its own `flake.nix` and `flake.lock`. There is **no root flake.nix** — commands must be run inside a subdirectory.

## Structure

- 39 independent flakes, one per directory
- Each has its own inputs, lockfile, and build — they don't share state
- Common inputs: `nixpkgs` (unpinned `github:nixos/nixpkgs` → latest master), `flake-utils`
- Sources are imported as `github:`/`git+` URLs with `flake = false`

## Commands

All commands run from within a flake's directory (e.g., `cd rpcs3 && ...`):

```
nix build .#<pkg>       # Build a specific package, creates ./result symlink
nix build .#default     # Build the default package
nix flake show .        # List all outputs (packages, devShell, ...)
nix flake update        # Update all input pins in flake.lock
nix develop .#devShell  # Enter devShell (see note below)
```

- Dev shells in `llama`, `mpv`, `mythtv`, `power-options`, `romextract` are exposed as a top-level `devShell` attribute, so `nix develop .#` fails with "Did you mean devShell?" — use `nix develop .#devShell`. (`uboot` uses standard `devShells.aarch64-linux.default`.)
- 10 flakes have **no `packages.default`** (`cucumber`, `gta`, `install-iso`, `mcp`, `mythtv`, `n64`, `nvim`, `raspi`, `romextract`, `rust`) — run `nix flake show .` to find the attribute names.

## Output conventions

- Most flakes expose `packages.default` as the primary output
- 13 also set `flakedPkgs = pkgs` (for overlay consumption)

## Notable deviations from the common pattern

| Flake | Quirk |
|---|---|
| `ctr` | No `nixpkgs` input — packages come entirely from the upstream `ctr-sdk` (CTR-ModSDK) flake |
| `uboot` | No `flake-utils`; hardcodes `aarch64-linux` + `armv7l-linux` targets (`u-boot-quartz64`, `u-boot-rpi2`) |
| `install-iso` | Outputs are `nixosConfigurations.rpi2` / `images.rpi2`, not packages |
| `sm` | Launch wrapper copies bundled `sm/sm.ini` (`${self}/sm.ini`) into `~/roms/sm/` before running |
| `nvim` | Builds mini.nvim plugins via `buildLuarocksPackage` + `buildNeovimPlugin`; no default package |
| `opentie` | Applies local `opentie/add-new-include.patch` |
| `radiance` | ROCm build via `rocmEnv` symlinkJoin; local patch `radiance-core-no-offload-compress.patch` keeps `rad_core` fat binaries uncompressed (the AQL backend rejects compressed bundles); `postInstall` wraps `hfget.sh` to put jq/curl on PATH |
| `openmw` | Exposes intermediates `bullet3`, `mygui`, `collada-dom`, `osg-openmw` as packages; default wrapper runs `openmw --data ~/roms/morrowind/` |
| `llama` | Two variants: `llama` (ggml-org, default) and `poolside-llama` (poolside fork) |
| `ace-step` | Python 3.12 packages with `torchWithRocm`, `triton`, etc. |
| `gta` | `gta3-bin`/`gta3-assets` + `vc-bin`/`vc-assets` composed into `gta3` / `gta-vc` launch wrappers; no default |
| `dsda-doom` | Per-WAD launch wrappers (`doom`, `doom2`, `tnt`, ...) expect `~/roms/doom/*.wad` |

- `llama` and `radiance` hardcode GPU targets `gfx1201;gfx1030` (`CMAKE_HIP_ARCHITECTURES` / `RAD_GPU_TARGETS`) — a different GPU means editing both flakes.

## Runtime data

Game/emulator launch wrappers expect game files under `~/roms/<game>/`: `sm` (`~/roms/sm`), `gta` (`~/roms/gta3`, `~/roms/gta-vc`), `openmw` (`--data ~/roms/morrowind/`), `dsda-doom` (`~/roms/doom`).

## Gotchas

- Local files next to `flake.nix` (patches, data like `sm/sm.ini`) must be tracked by git (`git add` or `git add -N`) or they won't appear in the git-backed flake source
- `.gitignore` only contains `result` — untracked cruft accumulates (currently e.g. `ctr/CTRPC.log`, `mpv/package-lock.json`, `mythtv/mythtv-35.0.tar.gz`, `uboot/u-boot-rk1.bin`); don't commit these
- `nixpkgs` is unpinned everywhere, so `nix flake update` pulls latest master; `kodi/flake.lock` is stale (Sep 2024), so updating it is a big jump
- No CI, tests, linting, or pre-commit hooks
- When adding packages, follow the existing pattern: `rec { packages.<name> = ...; packages.default = packages.<name>; }`
