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

      # clangd for editors started inside `nix develop`. compile_commands.json calls Nix's
      # g++ wrapper; --query-driver lets clangd ask it for the libstdc++/glibc include paths,
      # without which nothing (Qt included) resolves past the first #include <...>.
      clangd = pkgs.writeShellScriptBin "clangd" ''
        exec ${pkgs.clang-tools}/bin/clangd --query-driver='/nix/store/*-gcc-wrapper-*/bin/*' "$@"
      '';

      devShell = pkgs.mkShell {
        nativeBuildInputs = [
          clangd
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
          pkgs.laszip                                      # plugins/io_las
          pkgs.libpng pkgs.libjpeg pkgs.zlib               # external/texture-consolidation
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
        # Initialize only submodules that are not checked out ('-' in status), at any depth.
        # Each one is initialized from its own parent repo, so already checked-out
        # submodules are never reset or detached. quadwild-bimdf's nested submodules are
        # skipped: some live on an unreachable server, and that plugin is built OFF.
        qw=external/quadwild-bimdf
        n=0
        while :; do
          missing=$(git submodule status --recursive 2>/dev/null \
            | sed -n 's/^-[0-9a-f]* \([^ ]*\).*/\1/p' | grep -v "^$qw/" || true)
          [ -z "$missing" ] && break
          n=$((n + 1)); [ $n -gt 5 ] && { echo "submodules: still missing:" $missing >&2; exit 1; }
          for m in $missing; do
            parent=$(dirname "$m")
            while [ "$parent" != . ] && [ ! -e "$parent/.git" ]; do parent=$(dirname "$parent"); done
            echo "submodules: initializing $m"
            git -C "$parent" submodule update --init -- "''${m#"$parent"/}"
          done
        done
        echo "submodules: all initialized (nested ones of $qw skipped)"
      '';

      buildCmd = ''
        set -e
        ${setupScript}
        if [ ! -f build-nix/build.ninja ] || [ "''${1:-}" = --fresh ]; then
          cmake --fresh -S . -B build-nix -G Ninja \
            -DCMAKE_BUILD_TYPE=Release \
            -DCMAKE_EXPORT_COMPILE_COMMANDS=ON \
            -DMESHLAB2_REQUIRE_VCPKG_DEPS=OFF \
            -DMESHLAB2_PLUGIN_FILTER_QUADWILD=OFF
        elif [ ! -f build-nix/compile_commands.json ]; then
          cmake -DCMAKE_EXPORT_COMPILE_COMMANDS=ON build-nix   # trees configured before the flag
        fi
        # clangd looks for compile_commands.json in the source root.
        ln -sfn build-nix/compile_commands.json compile_commands.json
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
