{
  description = "llama.cpp flake";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs";
    flake-utils.url = "github:numtide/flake-utils";

    llama-src = {
      url = "github:ggml-org/llama.cpp";
      flake = false;
    };

    poolside-llama-src = {
      url = "github:poolsideai/llama.cpp";
      flake = false;
    };

    # Shaderc and its DEPS at exactly the revisions pinned in
    # ggml/src/ggml-vulkan/cmake/shaderc/sources.json. The Vulkan backend
    # compiles shaders at runtime with a from-source Shaderc, and its CMake
    # FetchContents these tarballs from codeload.github.com at configure time
    # unless GGML_VULKAN_SHADERC_SOURCE_DIR is set — which a sandboxed builder
    # (no network) cannot do. As flake inputs they are fetched client-side like
    # every other input; shadercTree below assembles them into the checkout
    # layout that variable expects.
    shaderc-src = {
      url = "github:google/shaderc/b64fd42c4a2a9d501c47aca5d3571f7673a5e9cc";
      flake = false;
    };

    glslang-src = {
      url = "github:KhronosGroup/glslang/e1b562a8bed273a02f30b59b66a5d499793cede5";
      flake = false;
    };

    spirv-tools-src = {
      url = "github:KhronosGroup/SPIRV-Tools/ef96ed763b43b59b33b31b362f09a02b729fa1c9";
      flake = false;
    };

    spirv-headers-src = {
      url = "github:KhronosGroup/SPIRV-Headers/04fd3caa1e8267e4d95c806cad901181728e1006";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      llama-src,
      poolside-llama-src,
      shaderc-src,
      glslang-src,
      spirv-tools-src,
      spirv-headers-src,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        # Codeload URLs of the four *-src inputs above, mirroring
        # ggml/src/ggml-vulkan/cmake/shaderc/sources.json. When llama.cpp
        # repins its shader compiler DEPS, sources.json and these URLs diverge
        # and evaluation fails below instead of silently building a mix.
        pinnedShadercDeps = {
          shaderc = "https://codeload.github.com/google/shaderc/tar.gz/b64fd42c4a2a9d501c47aca5d3571f7673a5e9cc";
          glslang = "https://codeload.github.com/KhronosGroup/glslang/tar.gz/e1b562a8bed273a02f30b59b66a5d499793cede5";
          spirv-tools = "https://codeload.github.com/KhronosGroup/SPIRV-Tools/tar.gz/ef96ed763b43b59b33b31b362f09a02b729fa1c9";
          spirv-headers = "https://codeload.github.com/KhronosGroup/SPIRV-Headers/tar.gz/04fd3caa1e8267e4d95c806cad901181728e1006";
        };

        # A Shaderc checkout for GGML_VULKAN_SHADERC_SOURCE_DIR: the shaderc
        # tree with third_party/{glslang,spirv-tools,spirv-headers} populated
        # (what utils/git-sync-deps would produce), assembled from the pinned
        # inputs instead of downloaded at configure time.
        shadercTree =
          let
            manifest = builtins.fromJSON (builtins.readFile "${llama-src}/ggml/src/ggml-vulkan/cmake/shaderc/sources.json");
            stale = builtins.filter (name: builtins.getAttr "url" (builtins.getAttr name manifest) != builtins.getAttr name pinnedShadercDeps) (builtins.attrNames pinnedShadercDeps);
          in
          if stale != [ ] then
            throw "llama.cpp repinned its Vulkan shader compiler DEPS: ${llama-src}/ggml/src/ggml-vulkan/cmake/shaderc/sources.json no longer matches pinnedShadercDeps in llama/flake.nix (stale: ${builtins.concatStringsSep ", " stale}). Bump the corresponding *-src inputs and their URLs there."
          else
            pkgs.stdenvNoCC.mkDerivation {
              name = "shaderc-checkout";

              src = shaderc-src;
              glslangSrc = glslang-src;
              spirvToolsSrc = spirv-tools-src;
              spirvHeadersSrc = spirv-headers-src;

              dontConfigure = true;
              dontBuild = true;

              unpackPhase = ''
                runHook preUnpack
                mkdir -p tree/third_party
                cp -a $src/. tree/
                # cp -a propagated the read-only (0555) store permissions onto
                # tree/third_party; the build directory has to stay writable.
                chmod -R u+w tree
                mkdir -p tree/third_party/glslang tree/third_party/spirv-tools tree/third_party/spirv-headers
                cp -a $glslangSrc/. tree/third_party/glslang/
                cp -a $spirvToolsSrc/. tree/third_party/spirv-tools/
                cp -a $spirvHeadersSrc/. tree/third_party/spirv-headers/
                runHook postUnpack
              '';

              installPhase = ''
                runHook preInstall
                mkdir -p $out
                cp -a tree/. $out/
                runHook postInstall
              '';
            };

      in
      rec {
        packages.llama = pkgs.stdenv.mkDerivation {
          name = "llama.cpp";
          src = llama-src;
          enableParallelBuilding = true;

          nativeBuildInputs = with pkgs; [
            cmake
            pkg-config
            # The Vulkan backend's from-source Shaderc build runs
            # find_package(Python COMPONENTS Interpreter REQUIRED) during its
            # configure step; the interpreter must be on the build PATH.
            python3
          ];

          buildInputs = with pkgs; [
            rocmPackages.clr
            rocmPackages.rocblas
            rocmPackages.hipblas
            rocmPackages.rocwmma
            rocmPackages.rccl
            openblas
            vulkan-headers
            vulkan-loader
            shaderc
            openvino
            onetbb
            openssl
          ];

          cmakeFlags = [
            (pkgs.lib.strings.cmakeFeature "CMAKE_BUILD_TYPE" "Release")
            (pkgs.lib.strings.cmakeBool "GGML_NATIVE" false)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_EXAMPLES" false)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_SERVER" true)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_UI" true)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_TESTS" false)
            (pkgs.lib.strings.cmakeBool "LLAMA_OPENSSL" true)
            (pkgs.lib.strings.cmakeBool "GGML_BLAS" true)
            (pkgs.lib.strings.cmakeBool "GGML_HIP" true)
            (pkgs.lib.strings.cmakeBool "GGML_HIP_ROCWMMA_FATTN" true)
            (pkgs.lib.strings.cmakeBool "GGML_HIP_RCCL" true)
            (pkgs.lib.strings.cmakeBool "GGML_RPC" true)
            (pkgs.lib.strings.cmakeBool "GGML_VULKAN" true)
            (pkgs.lib.strings.cmakeBool "GGML_BACKEND_DL" true)
            (pkgs.lib.strings.cmakeBool "GGML_OPENVINO" true)
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_COMPILER" "${pkgs.rocmPackages.llvm.clang}/bin/clang")
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_ARCHITECTURES" "gfx1201;gfx1030")
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_FLAGS" "-I${pkgs.rocmPackages.rocwmma}/include")
            # Use the locally assembled Shaderc tree instead of letting the
            # Vulkan backend FetchContent it from codeload.github.com at
            # configure time (no network in the build sandbox).
            (pkgs.lib.strings.cmakeFeature "GGML_VULKAN_SHADERC_SOURCE_DIR" "${shadercTree}")
          ];

          env = {
            ROCM_PATH = "${pkgs.rocmPackages.clr}";
            HIP_DEVICE_LIB_PATH = "${pkgs.rocmPackages.rocm-device-libs}/amdgcn/bitcode";
            INTEL_OPENVINO_DIR = "${pkgs.openvino}";
            OpenVINO_DIR = "${pkgs.openvino}/runtime/cmake";
          };
        };

        packages.poolside-llama = pkgs.stdenv.mkDerivation {
          name = "poolside llama.cpp";
          src = poolside-llama-src;
          enableParallelBuilding = true;

          nativeBuildInputs = with pkgs; [
            cmake
            pkg-config
          ];

          buildInputs = with pkgs; [
            rocmPackages.clr
            rocmPackages.rocblas
            rocmPackages.hipblas
            rocmPackages.rocwmma
            openblas
            vulkan-headers
            vulkan-loader
            shaderc
            openvino
            onetbb
            openssl
          ];

          cmakeFlags = [
            (pkgs.lib.strings.cmakeFeature "CMAKE_BUILD_TYPE" "Release")
            (pkgs.lib.strings.cmakeBool "GGML_NATIVE" false)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_EXAMPLES" false)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_SERVER" true)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_UI" true)
            (pkgs.lib.strings.cmakeBool "LLAMA_BUILD_TESTS" false)
            (pkgs.lib.strings.cmakeBool "LLAMA_OPENSSL" true)
            (pkgs.lib.strings.cmakeBool "GGML_BLAS" true)
            (pkgs.lib.strings.cmakeBool "GGML_HIP" true)
            (pkgs.lib.strings.cmakeBool "GGML_HIP_ROCWMMA_FATTN" true)
            (pkgs.lib.strings.cmakeBool "GGML_RPC" true)
            (pkgs.lib.strings.cmakeBool "GGML_VULKAN" true)
            (pkgs.lib.strings.cmakeBool "GGML_BACKEND_DL" true)
            (pkgs.lib.strings.cmakeBool "GGML_OPENVINO" true)
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_COMPILER" "${pkgs.rocmPackages.llvm.clang}/bin/clang")
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_ARCHITECTURES" "gfx1201;gfx1030")
            (pkgs.lib.strings.cmakeFeature "CMAKE_HIP_FLAGS" "-I${pkgs.rocmPackages.rocwmma}/include")
          ];

          env = {
            ROCM_PATH = "${pkgs.rocmPackages.clr}";
            HIP_DEVICE_LIB_PATH = "${pkgs.rocmPackages.rocm-device-libs}/amdgcn/bitcode";
            INTEL_OPENVINO_DIR = "${pkgs.openvino}";
            OpenVINO_DIR = "${pkgs.openvino}/runtime/cmake";
          };
        };

        packages.default = packages.llama;

        devShell = pkgs.mkShell {
          inputsFrom = [ packages.llama ];
        };
      }
    );
}
