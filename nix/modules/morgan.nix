{self, ...}: {
  flake.nixosModules.morgan = {pkgs, ...}: {
    users.users.morgan = {
      description = "Morgan";
      hashedPassword = "!";
      isNormalUser = true;
      openssh.authorizedKeys.keyFiles = self.lib.keyFiles "morgan";
      shell = pkgs.fish;
      uid = 1001;
    };
  };
}
