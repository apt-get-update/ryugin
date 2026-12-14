{
  # A pinned shell for the checks: gitleaks, govulncheck, golangci-lint.
  # The tests run on the host's Qt6 (`make test`); no Qt or compiler chain here.
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

  outputs = { nixpkgs, ... }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
    in {
      devShells.x86_64-linux.default = pkgs.mkShellNoCC {
        packages = with pkgs; [ go golangci-lint gitleaks govulncheck ];
      };
    };
}
