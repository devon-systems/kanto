{self, ...}: {
  flake.nixosModules.lemonade = {
    key = "kanto.nixosModules.lemonade";
    imports = [self.nixosModules.amdNpu];

    hardware.amd-npu = {
      enable = true;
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
  };
}
