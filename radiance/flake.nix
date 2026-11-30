{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs";
    flake-utils.url = "github:numtide/flake-utils";

    radiance-src = {
      url = "git+https://codeberg.org/StillDeadCode/radiance.git";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      radiance-src,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        /*
          A single store path with the shape of a ROCm installation (bin/,
          include/, lib/, amdgcn/, lib/cmake/hip-lang), so radiance's CMake
          and ROCm's clang can treat it as an ordinary ROCm root.
        */
        rocmEnv = pkgs.symlinkJoin {
          name = "rocm-combined";
          paths = with pkgs.rocmPackages; [
            hipcc
            llvm.clang
            rocm-device-libs
            hip-common
            clr
            rocm-runtime
          ];
        };

        hfgetDeps = pkgs.symlinkJoin {
          name = "hfget-deps";
          paths = with pkgs; [
            jq
            curl
            coreutils
            gawk
            findutils
            gnused
            bash
          ];
        };
      in
      rec {
        packages.radiance = pkgs.stdenv.mkDerivation {
          name = "radiance";
          src = radiance-src;

          nativeBuildInputs = with pkgs; [
            cmake
            pkg-config
          ];

          buildInputs = with pkgs; [
            jq
            ffmpeg
          ];

          /*
            ROCm's clang (7.x / LLVM 22, what nixpkgs ships) compresses
            offload bundles by default (fat binary magic CCOB), but the AQL
            backend extracts the code object from the embedded fat binary
            itself and refuses a compressed bundle at first launch: "the fat
            binary is a compressed offload bundle; build the kernel library
            without --offload-compress". rad_hipify() already forces the
            uncompressed form for kernel plugins, but not for the engine's
            own kernels in rad_core (aql_blit.hip, advance.hip, wtab.hip,
            xprefetch.hip), so without this patch every device dispatch
            fails. (Cannot be passed via cmakeFlags: a multi-word -D value
            is word-split by the build hook.) Drop the patch once upstream
            applies it.
          */
          patches = [ ./radiance-core-no-offload-compress.patch ];

          NIX_CFLAGS_COMPILE = [
            "-Wno-error=format-security"
          ];

          cmakeFlags = [
            # A STRING cache variable upstream (ON | OFF | AUTO), not a
            # boolean: ON makes a missing hipcc a hard error instead of
            # silently skipping the device build.
            "-DRAD_WITH_HIP=ON"
            # Plain string, not cmakeBool: upstream compares this with
            # STREQUAL "ON"/"OFF" (a STRING tri-state), so a :BOOL=TRUE flag
            # is treated as AUTO and the "ON but not found" hard error never
            # fires.
            "-DRAD_WITH_FFMPEG=ON"
            (pkgs.lib.strings.cmakeFeature "RAD_GPU_TARGETS" "gfx1201;gfx1030")

            (pkgs.lib.strings.cmakeFeature "RAD_HIPCC" "${rocmEnv}/bin/hipcc")
            (pkgs.lib.strings.cmakeFeature "RAD_HIP_RUNTIME" "${rocmEnv}/lib/libamdhip64.so")
            (pkgs.lib.strings.cmakeFeature "RAD_HSA_RUNTIME" "${rocmEnv}/lib/libhsa-runtime64.so")
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_COMPILER" "${rocmEnv}/bin/clang++")
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_COMPILER_ROCM_ROOT" "${rocmEnv}")
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_FLAGS" "--rocm-path=${rocmEnv}")

            (pkgs.lib.strings.cmakeBool "RAD_BUILD_TESTS" false)

          ];

          /*
            The engine runs hfget.sh as
            `sh <exe>/../libexec/radiance/hfget.sh` with the server's
            environment, so the script's PATH is all that decides whether jq
            and friends resolve. Replace the installed script with a wrapper
            that prepends hfgetDeps to PATH; fixupPhase patches the wrapper's
            shebang.
          */
          postInstall = ''
            real=$out/libexec/radiance/hfget.sh.real
            mv $out/libexec/radiance/hfget.sh $real
            printf '%s\n' \
              '#!/bin/sh' \
              'PATH=${hfgetDeps}/bin:$PATH' \
              'export PATH' \
              "exec $real \"\$@\"" \
              > $out/libexec/radiance/hfget.sh
            chmod +x $out/libexec/radiance/hfget.sh
          '';
        };

        packages.default = packages.radiance;
      }
    );
}
