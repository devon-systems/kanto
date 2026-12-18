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

    # Import order affects merged lists such as systemPackages and firewall ports.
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
      alyPackages
      morgan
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
      wifi

      backups
      backupMetrics
      k3s
      lemonade
      strata
      halogen
      comfyui
      ollama

      alloy
      observabilityCanary
      loki
      telemetryFirewall
      prometheus
      prometheusAlerts
      workloadRules

      vermilion
    ];
  };

  blzrd.nodes.vermilion = {
    output = self.nixosConfigurations.vermilion.config.system.build.toplevel;
    type = "nixos";
    user = "root";
  };
}
