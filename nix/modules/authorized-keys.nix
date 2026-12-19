{self, ...}: let
  alyKeys = self.lib.keyFiles "aly";
in {
  flake.nixosModules.authorizedKeys = {
    imports = [self.nixosModules.sshd];

    users.users = {
      aly.openssh.authorizedKeys.keyFiles = alyKeys;
      root.openssh.authorizedKeys.keyFiles = alyKeys;
    };
  };
}
