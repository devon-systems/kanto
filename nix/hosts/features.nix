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
      shellTools
      sudo
      direnv
      htop

      journald
      headless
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
  };
}
