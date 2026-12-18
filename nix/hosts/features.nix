{
  inputs,
  self,
  ...
}: {
  # Import order affects merged lists such as systemPackages and user packages.
  _module.args.features = {
    nixos = with self.nixosModules; [
      inputs.determinate.nixosModules.default
      inputs.disko.nixosModules.disko
      nixpkgs
      sops
      autoUpgrade
      comin
      nh
      nix

      locale
      timezone
      immutableUsers
      authorizedKeys
      fish
      aly
      sudo
      direnv
      htop

      journald
      fstrim
      fwupd
      btrfsScrub
      tuned
      lanzaboote
      networkmanager
      resolved
      sshd
      tailscale
    ];

    alyTools = with self.nixosModules; [
      age
      bun
      codex
      duf
      dust
      gh
      imagemagick
      jq
      just
      lazygit
      nodejs
      opencode
      ripgrep
      uv
    ];
  };
}
