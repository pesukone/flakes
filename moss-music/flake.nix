{
  description = "MOSS-Music: open music-understanding model, packaged from OpenMOSS/MOSS-Music PR #9 (Transformers v5, CUDA/ROCm/XPU/CPU support) against ROCm PyTorch";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs";
    flake-utils.url = "github:numtide/flake-utils";

    moss-music-src = {
      # Head of OpenMOSS/MOSS-Music#9 (branch amd-intel-support,
      # "Support NVIDIA, AMD, Intel and CPU on Transformers v5").
      # git+https on purpose: codeload tarballs arrive truncated on this
      # network. "nix flake update" tracks the PR head.
      url = "git+https://github.com/OpenMOSS/MOSS-Music?ref=refs/pull/9/head";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      moss-music-src,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        # Swap torch for the ROCm build across the whole python package set so
        # torchaudio and accelerate link against the same torch: mixing
        # torchWithRocm with stock torchaudio would install two conflicting
        # torch copies into one environment.
        # The override is inlined instead of using prev.torchWithRocm: that
        # alias is `self.torch.override {...}`, and self.torch resolves back
        # through this very override -> infinite recursion. Building from
        # prev.torch / prev.triton (callPackage-based, no self-references)
        # cannot loop; the arguments match nixpkgs's torchWithRocm exactly.
        pythonPackages = pkgs.python313Packages.overrideScope (
          final: prev: {
            torch = prev.torch.override {
              triton = prev.triton.override { cudaSupport = false; };
              rocmSupport = true;
              cudaSupport = false;
            };

            # gradio declares itself broken while mcp >= 2
            # (gradio-app/gradio#13921), and nixpkgs refuses to evaluate
            # broken packages — including gradio's internal
            # sans-reverse-dependencies variant (pulled in via hf-gradio /
            # gradio-client), which builds from self.gradio and so cannot be
            # fixed by overriding only the outer gradio. Nothing else in this
            # closure uses mcp, so pinning the scope to mcp 1.x — the
            # combination gradio 6.29 supports — unblocks the devShell.
            mcp = prev.mcp_1;
          }
        );

        # moss_music.processing_moss_music imports torchaudio at module load,
        # so it is a hard dependency. torchcodec is filtered out of its
        # dependencies: upstream ships no ROCm build, and MOSS-Music decodes
        # via ffmpeg on ROCm anyway (torchaudio.load is only attempted on
        # CUDA/CPU, where its failure is caught and ffmpeg takes over). This
        # also saves a heavy cmake build.
        # Consequently the test suite is disabled (doCheck = false ->
        # doInstallCheck = false): its dataset tests all call torchaudio.load,
        # which needs torchcodec — a local build failed 108 tests, every one
        # of them ModuleNotFoundError: torchcodec, while the 2139 others
        # passed and the ROCm extensions compiled cleanly. `import torchaudio`
        # is still verified by moss-music's own pythonImportsCheck.
        torchaudio = pythonPackages.torchaudio.overridePythonAttrs (
          old: {
            dependencies = builtins.filter (dep: dep.pname != "torchcodec") old.dependencies;
            doCheck = false;
          }
        );

        moss-music = pythonPackages.buildPythonPackage {
          pname = "moss-music";
          version = "0.1.0";
          src = moss-music-src;
          pyproject = true;

          # The PR pins tqdm>=4.70.1; 4.70.1/4.70.2 exist on PyPI but no
          # nixpkgs revision carries them yet (unstable: 4.70.0), so
          # pythonRuntimeDepsCheckHook fails the build. Relax to >=4.70 —
          # satisfied by 4.70.0 and by whatever nixpkgs picks up later.
          patches = [ ./tqdm-pin.patch ];

          build-system = [ pythonPackages.setuptools ];

          # bitsandbytes (MOSS_MUSIC_QUANT int8/int4) is deliberately absent:
          # nixpkgs carries 0.49.2 while the PR asks for >=0.50.2, and its
          # ROCm kernel build is expensive. 16 GB GPUs can spill layers to
          # RAM with MOSS_MUSIC_MAX_GPU_GB instead (accelerate only).
          dependencies = [
            pythonPackages.accelerate
            pythonPackages.einops
            pythonPackages.numpy
            pythonPackages.requests
            pythonPackages.safetensors
            pythonPackages.scipy
            pythonPackages.tiktoken
            pythonPackages.torch
            torchaudio
            pythonPackages.transformers
            pythonPackages.tqdm
          ];

          # ffmpeg is required at runtime for MP3 decode (moss_music/audio_io.py);
          # it is not a python package, so the devShell provides it.

          # Smoke test: imports torch (ROCm), torchaudio, transformers v5 and
          # every moss_music module.
          pythonImportsCheck = [ "moss_music.hf_inference" ];

          meta = with pkgs.lib; {
            description = "Open music-understanding model: captioning, lyrics transcription, structural analysis, musical QA";
            homepage = "https://github.com/OpenMOSS/MOSS-Music";
            # Provisional upstream: the PR's LICENSE is an unconfirmed Apache-2.0.
            license = licenses.asl20;
            platforms = platforms.linux;
          };
        };
      in
      rec {
        packages.moss-music = moss-music;
        packages.default = moss-music;

        # nix develop -> python with moss_music + gradio (for app.py) + ffmpeg.
        # Weights are not bundled; the first run downloads
        # OpenMOSS-Team/MOSS-Music-8B-Instruct from the HF hub.
        devShells.default = pkgs.mkShell {
          packages = [
            (pythonPackages.python.withPackages (
              ps: [
                moss-music
                # gradio's pytest suite is flaky in the nix build sandbox
                # (test_streamed_video_is_one_continuous_stream measured a
                # 0.31 s deviation against its 0.3 s threshold; 334/335
                # passed). Here gradio only serves app.py interactively, so
                # the suite is skipped.
                (ps.gradio.overridePythonAttrs (old: { doCheck = false; }))
              ]
            ))
            pkgs.ffmpeg
          ];
        };
      }
    );
}