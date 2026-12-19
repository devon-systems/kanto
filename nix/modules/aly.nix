{self, ...}: {
  flake.nixosModules.aly = {
    config,
    lib,
    pkgs,
    ...
  }: {
    imports = [
      self.nixosModules.fish
      self.nixosModules.sops
    ];

    nix.settings.trusted-users = lib.mkAfter ["aly"];

    sops.secrets.aly-password = {
      neededForUsers = true;
      sopsFile = self.lib.repoFile "secrets/aly-password.yaml";
    };

    users.groups.aly = {};
    users.users.aly = {
      group = "aly";
      description = "Aly Raffauf";
      extraGroups = ["networkmanager" "wheel"];
      hashedPasswordFile = config.sops.secrets.aly-password.path;
      isNormalUser = true;
      shell = pkgs.fish;
      uid = 1000;
    };
  };
}
