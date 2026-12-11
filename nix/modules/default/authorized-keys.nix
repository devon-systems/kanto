_: {
  flake.nixosModules.default = {
    lib,
    self,
    ...
  }: let
    keysDirectory = self + "/keys";
    alyKeyFiles = lib.pipe (builtins.readDir keysDirectory) [
      builtins.attrNames
      (lib.filter (file: lib.hasPrefix "aly_" file && lib.hasSuffix ".pub" file))
      (lib.map (file: self.lib.repoFile "keys/${file}"))
    ];
  in {
    users.users.root.openssh.authorizedKeys.keyFiles = alyKeyFiles;
  };
}
