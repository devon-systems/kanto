{self, ...}: {
  flake.nixosModules.backups = {
    imports = [self.nixosModules.sops];

    sops.secrets = {
      restic-password = {
        sopsFile = self.lib.repoFile "secrets/restic.yaml";
        key = "PASSWORD";
      };
      rclone-b2 = {
        sopsFile = self.lib.repoFile "secrets/b2.yaml";
        key = "rclone_config";
      };
    };
  };
}
