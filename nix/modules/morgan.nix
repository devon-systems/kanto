_: {
  flake.nixosModules.morgan = {pkgs, ...}: {
    users.users.morgan = {
      description = "Morgan";
      hashedPassword = "!";
      isNormalUser = true;
      shell = pkgs.fish;
      uid = 1001;
    };
  };
}
