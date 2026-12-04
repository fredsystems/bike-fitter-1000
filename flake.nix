{
  description = "bike-fitter-1000 — bike fit solver and side-view visualizer";

  inputs = {
    precommit.url = "github:FredSystems/pre-commit-checks";
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs =
    {
      self,
      precommit,
      nixpkgs,
      ...
    }:
    let
      systems = precommit.lib.supportedSystems;

      pkgsFor =
        system:
        import nixpkgs {
          inherit system;
          overlays = [ precommit.overlays.rust ];
        };

      # The one Rust toolchain: package build, dev shell and lint hooks.
      # The wasm32 target lives in rust-toolchain.toml so every one of
      # those picks it up without a separate override.
      rustToolchainFor = system: (pkgsFor system).rust-bin.fromRustupToolchainFile ./rust-toolchain.toml;
    in
    {
      ##########################################################################
      ## PACKAGES — build the GUI binary
      ##########################################################################
      packages = builtins.listToAttrs (
        map (system: {
          name = system;
          value =
            let
              pkgs = pkgsFor system;

              rustToolchain = rustToolchainFor system;

              rustPlatform = pkgs.makeRustPlatform {
                cargo = rustToolchain;
                rustc = rustToolchain;
              };

              # Runtime libs needed by egui/winit/wgpu on Linux.
              runtimeLibs = [
                pkgs.libxkbcommon
              ]
              ++ pkgs.lib.optionals pkgs.stdenv.isLinux [
                pkgs.wayland
                pkgs.libGL
                pkgs.vulkan-loader
              ];

              runtimeLibPath = pkgs.lib.makeLibraryPath runtimeLibs;
            in
            {
              default = rustPlatform.buildRustPackage {
                pname = "bike-fitter-1000";
                version = "0.1.0";
                src = pkgs.lib.cleanSource ./.;
                cargoLock.lockFile = ./Cargo.lock;

                nativeBuildInputs = [
                  pkgs.pkg-config
                  pkgs.makeWrapper
                ];
                buildInputs = runtimeLibs;

                postInstall = pkgs.lib.optionalString pkgs.stdenv.isLinux ''
                  wrapProgram $out/bin/bike-fitter-1000 \
                    --prefix LD_LIBRARY_PATH : ${runtimeLibPath}
                '';
              };
            };
        }) systems
      );

      ##########################################################################
      ## CHECKS — pre-commit (base + rust)
      ##########################################################################
      checks = builtins.listToAttrs (
        map (system: {
          name = system;
          value = {
            pre-commit-check = precommit.lib.mkCheck {
              inherit system;
              src = ./.;
              check_rust = true;
              rustToolchain = rustToolchainFor system;
              enableXtask = false;
              extraExcludes = [
                "^docs/"
                "^data/"
              ];
            };
          };
        }) systems
      );

      ##########################################################################
      ## DEV SHELLS
      ##########################################################################
      devShells = builtins.listToAttrs (
        map (system: {
          name = system;
          value =
            let
              pkgs = pkgsFor system;
              chk = self.checks.${system}."pre-commit-check";

              # Same toolchain as the package build, with the wasm32 target
              # (from rust-toolchain.toml) so `cargo build --target
              # wasm32-unknown-unknown` works out of the box for the web
              # crate.
              rustToolchain = rustToolchainFor system;

              runtimeLibs = [
                pkgs.libxkbcommon
                pkgs.libGL
              ]
              ++ pkgs.lib.optionals pkgs.stdenv.isLinux [
                pkgs.wayland
                pkgs.vulkan-loader
              ];
            in
            {
              default = pkgs.mkShell {
                buildInputs = [
                  rustToolchain
                  pkgs.pkg-config
                  # Wasm pipeline: trunk drives the build; wasm-bindgen-cli
                  # generates the JS shim. binaryen's wasm-opt is what
                  # trunk shells out to for release-mode minification.
                  pkgs.trunk
                  pkgs.wasm-bindgen-cli
                  pkgs.binaryen
                ]
                ++ chk.enabledPackages;

                LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath runtimeLibs;

                shellHook = ''
                  ${chk.shellHook}
                  alias pre-commit="pre-commit run --all-files"
                '';
              };
            };
        }) systems
      );
    };
}
