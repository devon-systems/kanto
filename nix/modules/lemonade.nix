{inputs, ...}: {
  flake.nixosModules.lemonade = {config, ...}: {
    key = "kanto.nixosModules.lemonade";
    imports = [inputs.nix-amd-ai.nixosModules.default];

    nix.settings = {
      substituters = ["https://nix-amd-ai.cachix.org"];
      trusted-public-keys = ["nix-amd-ai.cachix.org-1:F4OU4vw/lV2oiG6SBHZ+nqjl4EFJuqI4X9A7pvaBmhQ="];
    };

    hardware.amd-npu = {
      enable = true;
      enableNPU = false;
      enableFastFlowLM = false;
      enableImageGen = false;
      enableROCm = true;
      lemonade = {
        user = "lemonade";
        cacheDir = "/var/lib/lemonade/models";
        desktopApp.enable = false;
      };
    };

    users.groups.lemonade = {};
    users.users.lemonade = {
      isSystemUser = true;
      group = "lemonade";
      extraGroups = ["render" "video"];
      home = "/var/lib/lemonade";
      createHome = true;
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/lemonade/models/hf 0750 lemonade lemonade -"
      "d /var/lib/lemonade/models/lemonade 0750 lemonade lemonade -"
    ];

    networking.firewall.interfaces.cni0.allowedTCPPorts = [config.hardware.amd-npu.lemonade.port];
  };
}
