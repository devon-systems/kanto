{
  lib,
  self,
  ...
}: {
  # Hash a single repository file into the Nix store so unrelated repo edits
  # do not invalidate host derivations.
  flake.lib.repoFile = path:
    builtins.path {
      path = self + "/${path}";
      name = baseNameOf path;
    };

  flake.lib.keyFiles = user:
    lib.pipe (builtins.readDir (self + "/keys")) [
      builtins.attrNames
      (lib.filter (file: lib.hasPrefix "${user}_" file && lib.hasSuffix ".pub" file))
      (map (file: self.lib.repoFile "keys/${file}"))
    ];
}
