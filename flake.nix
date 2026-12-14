{
  # A pinned shell for the tests: `nix develop -c sh tests/run.sh`.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { nixpkgs, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      qt = with pkgs.qt6; [ qtbase qtdeclarative qtmultimedia qtsvg pkgs.kdePackages.purpose ];
      qt6 = pkgs.qt6;
    in {
      devShells.x86_64-linux.default = pkgs.mkShell {
        packages = with pkgs; [ go golangci-lint pkg-config gcc dbus pulseaudio qt6.qttools qt6.qtshadertools gitleaks govulncheck ] ++ qt;
        # Nix's Qt, its plugins and QML modules only: never Arch's /usr/lib/qt6.
        QT_PLUGIN_PATH = pkgs.lib.makeSearchPath "lib/qt-6/plugins" qt;
        QML_IMPORT_PATH = pkgs.lib.makeSearchPath "lib/qt-6/qml" qt;
        QT_BIN = "${qt6.qtdeclarative}/bin";
        LRELEASE = "${qt6.qttools}/bin/lrelease";
        QSB = "${qt6.qtshadertools}/bin/qsb";
        shellHook = "unset QT_QPA_PLATFORMTHEME";
      };
    };
}
