{
  description = "mcp servers";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs";
    flake-utils.url = "github:numtide/flake-utils";

    postgres-mcp-src = {
      url = "github:crystaldba/postgres-mcp";
      flake = false;
    };

    # Pinned to the last rev with a plain npm build: upstream main switched to a
    # Chromium gn/ninja build (autoninja -C ../out/Default), which is not
    # buildable with buildNpmPackage. The devtools-frontend submodule its
    # tsconfig compiles is spliced in from a tarball of the pinned commit
    # instead — see devtools-frontend-src below (submodules=1 would fetch the
    # enormous devtools-frontend git repo on every re-lock).
    chrome-devtools-mcp-src = {
      url = "github:ChromeDevTools/chrome-devtools-mcp/17c671899b557d63e76e21f18af323616dd2ee8e";
      flake = false;
    };

    comfy-mcp-src = {
      url = "github:Comfy-Org/comfy-mcp";
      flake = false;
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      flake-utils,
      postgres-mcp-src,
      chrome-devtools-mcp-src,
      comfy-mcp-src,
    }:
    flake-utils.lib.eachDefaultSystem (
      system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        # The devtools-frontend submodule commit pinned by chrome-devtools-mcp
        # (rev 17c6718). Its tsconfig compiles a subset of the submodule, so the
        # tree is needed at build time; a tarball of the pinned commit is
        # fetched instead of the multi-GB git repo.
        devtools-frontend-src = pkgs.fetchurl {
          url = "https://github.com/ChromeDevTools/devtools-frontend/archive/717509a45bfc11f9d7c5f0453ebe48761ef18bae.tar.gz";
          hash = "sha256-2gzZsLk8L67Vrr3zG7TlliLWBTIlDBXFFsPwyMShlcI=";
        };
      in
      {
        packages.postgres-mcp = pkgs.python3Packages.buildPythonPackage {
          name = "postgres-mcp";
          src = postgres-mcp-src;
          pyproject = true;

          nativeBuildInputs = with pkgs.python3Packages; [
            hatchling
          ];

          dependencies = with pkgs.python3Packages; [
            attrs
            humanize
            instructor
            mcp
            pglast
            psycopg-pool
            psycopg
          ];
        };

        packages.chrome-devtools-mcp = pkgs.buildNpmPackage {
          name = "chrome-devtools-mcp";
          src = chrome-devtools-mcp-src;

          npmDepsHash = "sha256-eYydcdidC990mFIdUNXqKoYpnuDhX3+dCaAE5GHyF3M=";

          # Ship the rollup bundle (what upstream publishes to npm) instead of
          # the raw tsc output: the bundle inlines the runtime dependencies,
          # which npmInstallHook would otherwise prune as devDependencies.
          npmBuildScript = "bundle";

          postPatch = ''
            mkdir -p third_party/devtools-frontend
            ${pkgs.gnutar}/bin/tar xzf ${devtools-frontend-src} --strip-components=1 -C third_party/devtools-frontend
          '';

          # Upstream's npm `prepare` script is not run (npmConfigHook uses
          # `npm ci --ignore-scripts`); it strips the conflicting global
          # HTMLElementEventMap declaration from @paulirish/trace_engine, which
          # would otherwise fail tsc with TS2717 against the vendored
          # devtools-frontend sources.
          preBuild = ''
            node scripts/prepare.ts
          '';
        };

        packages.comfy-mcp = pkgs.python3Packages.buildPythonPackage {
          pname = "comfy-mcp";
          version = "0.12.0";
          src = comfy-mcp-src;
          pyproject = true;

          nativeBuildInputs = with pkgs.python3Packages; [
            setuptools
          ];

          dependencies = with pkgs.python3Packages; [
            mcp
            pydantic
            anyio
          ];

          nativeCheckInputs = with pkgs.python3Packages; [
            pytestCheckHook
          ];

          pythonImportsCheck = [ "comfy_mcp" ];

          meta = with pkgs.lib; {
            description = "MCP server for ComfyUI — a thin wrapper over comfy-cli";
            homepage = "https://github.com/Comfy-Org/comfy-mcp";
            license = licenses.agpl3Plus;
            mainProgram = "comfy-mcp";
          };
        };
      }
    );
}
