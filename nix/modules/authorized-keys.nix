{
  lib,
  self,
  ...
}: let
  keyFiles = user:
    lib.pipe (builtins.readDir (self + "/keys")) [
      builtins.attrNames
      (lib.filter (file: lib.hasPrefix "${user}_" file && lib.hasSuffix ".pub" file))
      (map (file: self.lib.repoFile "keys/${file}"))
    ];
  alyKeys = keyFiles "aly";
in {
  flake.nixosModules.authorizedKeys.users.users = {
    aly.openssh.authorizedKeys.keyFiles = alyKeys;
    root.openssh.authorizedKeys.keyFiles = alyKeys;
    morgan.openssh.authorizedKeys.keyFiles = keyFiles "morgan";
  };
}
