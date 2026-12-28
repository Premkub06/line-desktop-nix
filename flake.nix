{
  description = "LINE Desktop for Linux (Wine Staging 11.x, LINE Seed Sans TH, Twemoji color emoji, DLL signing, Voice/Video Call & XWayland shadow shim)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
      };
      lineDesktop = pkgs.callPackage ./. { };
    in
    {
      packages.${system} = {
        line-desktop = lineDesktop;
        default = lineDesktop;
      };

      apps.${system} = {
        line-desktop = {
          type = "app";
          program = "${lineDesktop}/bin/line-desktop";
        };
        default = self.apps.${system}.line-desktop;
      };

      overlays.default = final: _prev: {
        line-desktop = final.callPackage ./. { };
      };

      nixosModules.default =
        { pkgs, ... }:
        {
          nixpkgs.overlays = [ self.overlays.default ];
          environment.systemPackages = [ pkgs.line-desktop ];
        };
    };
}
