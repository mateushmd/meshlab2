# Local NixOS build environment for MeshLab (meshlab2). Not used by CI or vcpkg.
#
#   nix run path:./nix#setup      init submodules that are not checked out yet
#   nix run path:./nix#build      setup + configure (first time / --fresh) + build into build-nix/
#   nix run path:./nix            run build-nix/MeshLab
#   nix develop path:./nix        interactive shell with the toolchain
#
# The apps register build-nix/.nix-profile as a GC root, so nix-collect-garbage
# no longer deletes the libraries the built binary is linked against.
{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};
      qt = pkgs.qt6;
      python = pkgs.python3.withPackages (ps: [ ps.nanobind ps.numpy ]);

      tinygltf2 = pkgs.tinygltf.overrideAttrs (_: rec {
        version = "2.9.6";
        src = pkgs.fetchFromGitHub {
          owner = "syoyo";
          repo = "tinygltf";
          rev = "v${version}";
          hash = "sha256-ZRVnFFocmYdT4XPGWO9rbs7QILArurA5Vz0O77exyyo=";
        };
        cmakeFlags = [ "-DTINYGLTF_BUILD_LOADER_EXAMPLE=OFF" "-DTINYGLTF_HEADER_ONLY=ON" "-DTINYGLTF_INSTALL=ON" ];
        patches = [ ];
        postPatch = "";
        postInstall = "";
      });

      lib3mfDev = pkgs.runCommand "lib3mf-dev-fixed" { } ''
        mkdir -p $out
        cp -rs ${pkgs.lib3mf.dev}/. $out
        chmod -R u+w $out
        ln -s lib3mf/Bindings $out/include/Bindings
      '';

      rapidobj = pkgs.runCommand "rapidobj-1.1" {
        src = pkgs.fetchFromGitHub {
          owner = "guybrush77";
          repo = "rapidobj";
          rev = "v1.1";
          hash = "sha256-voq7DQSbRO2samSd5D8L+1mmVp8Cqv4nzsGtiujVqMc=";
        };
      } "mkdir -p $out && cp -r $src/include $out/";

      devShell = pkgs.mkShell {
        nativeBuildInputs = [
          pkgs.cmake pkgs.ninja pkgs.pkg-config pkgs.git python
          qt.qttools qt.qtshadertools
        ];
        buildInputs = [
          qt.qtbase qt.qtsvg qt.qtwayland qt.qtshadertools
          pkgs.eigen pkgs.cgal pkgs.gmp pkgs.mpfr pkgs.boost pkgs.libigl pkgs.geogram
          pkgs.embree pkgs.tbb pkgs.draco tinygltf2 lib3mfDev rapidobj
          pkgs.libe57format pkgs.xercesc pkgs.stb pkgs.muparser pkgs.glm pkgs.nanoflann
          pkgs.fmt pkgs.qhull pkgs.jsoncpp pkgs.openblas pkgs.llvmPackages.openmp
          pkgs.vulkan-headers pkgs.vulkan-loader pkgs.libGL
        ];
        shellHook = ''
          export nanobind_DIR="$(python3 -m nanobind --cmake_dir)"
          export QT_PLUGIN_PATH="${qt.qtbase}/${qt.qtbase.qtPluginPrefix}:${qt.qtsvg}/${qt.qtbase.qtPluginPrefix}:${qt.qtwayland}/${qt.qtbase.qtPluginPrefix}"
          export LD_LIBRARY_PATH="${pkgs.lib.makeLibraryPath [ pkgs.vulkan-loader pkgs.libGL ]}:/run/opengl-driver/lib''${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        '';
      };

      inShell = name: cmd: pkgs.writeShellScript name ''
        set -euo pipefail
        if [ ! -f CMakePresets.json ] || [ ! -d vcglib ]; then
          echo "run this from the meshlab2 repo root" >&2; exit 1
        fi
        mkdir -p build-nix
        exec ${pkgs.nix}/bin/nix develop "path:${self}" \
          --profile build-nix/.nix-profile --command bash -c ${pkgs.lib.escapeShellArg cmd} -- "$@"
      '';

      setupScript = pkgs.writeShellScript "meshlab-setup" ''
        set -euo pipefail
        export PATH=${pkgs.git}/bin:$PATH
        if [ ! -f .gitmodules ] || [ ! -f CMakePresets.json ]; then
          echo "run this from the meshlab2 repo root" >&2; exit 1
        fi
        missing=$(git submodule status | sed -n 's/^-[0-9a-f]* \([^ ]*\).*/\1/p')
        if [ -z "$missing" ]; then
          echo "submodules: all initialized"
        else
          echo "submodules: initializing" $missing
          git submodule update --init -- $missing
        fi
      '';

      buildCmd = ''
        set -e
        ${setupScript}
        if [ ! -f build-nix/build.ninja ] || [ "''${1:-}" = --fresh ]; then
          cmake --fresh -S . -B build-nix -G Ninja \
            -DCMAKE_BUILD_TYPE=Release \
            -DMESHLAB2_REQUIRE_VCPKG_DEPS=OFF \
            -DMESHLAB2_PLUGIN_FILTER_QUADWILD=OFF
        fi
        cmake --build build-nix
      '';
    in {
      devShells.${system}.default = devShell;
      apps.${system} = {
        setup = { type = "app"; program = "${setupScript}"; };
        build = { type = "app"; program = "${inShell "meshlab-build" buildCmd}"; };
        default = { type = "app"; program = "${inShell "meshlab-run" ''exec build-nix/MeshLab "$@"''}"; };
      };
    };
}
