{
  features,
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

    modules =
      features.nixos
      ++ features.alyTools
      ++ [
        self.nixosModules.morgan
        self.nixosModules.wifi
        self.nixosModules.backups
        self.nixosModules.backupMetrics
        self.nixosModules.k3s
        self.nixosModules.lemonade
        self.nixosModules.strata
        self.nixosModules.podman
        self.nixosModules.halogen
        self.nixosModules.comfyui
        self.nixosModules.ollama

        self.nixosModules.alloy
        self.nixosModules.observabilityCanary
        self.nixosModules.loki
        self.nixosModules.telemetryFirewall
        self.nixosModules.prometheus
        self.nixosModules.prometheusAlerts
        self.nixosModules.workloadRules

        self.nixosModules.vermilion
      ];
  };

  blzrd.nodes.vermilion = {
    output = self.nixosConfigurations.vermilion.config.system.build.toplevel;
    type = "nixos";
    user = "root";
  };
}
