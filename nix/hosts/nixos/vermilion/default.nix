{
  inputs,
  self,
  ...
}: {
  flake.nixosModules.vermilion = {
    hardware.facter.reportPath = ./facter.json;
    networking.hostName = "vermilion";
    system.stateVersion = "26.05";
  };

  flake.nixosConfigurations.vermilion = inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";

    modules = with self.nixosModules; [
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

      morgan
      wifi
      backups
      backupMetrics
      k3s
      lemonade
      strata
      podman
      halogen
      comfyui
      ollama

      alloy
      observabilityCanary

      vermilion
    ];
  };

  blzrd.nodes.vermilion = {
    output = self.nixosConfigurations.vermilion.config.system.build.toplevel;
    type = "nixos";
    user = "root";
  };
}
