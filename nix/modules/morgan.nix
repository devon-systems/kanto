{self, ...}: {
  flake.nixosModules.morgan = {pkgs, ...}: {
    imports = [
      self.nixosModules.fish
      self.nixosModules.sshd
    ];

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
