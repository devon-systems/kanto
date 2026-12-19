{
  lib,
  self,
  ...
}: {
  flake.lib = {
    # Hash a single repository file into the Nix store so unrelated repo edits
    # do not invalidate host derivations.
    repoFile = path:
      builtins.path {
        path = self + "/${path}";
        name = baseNameOf path;
      };

    keyFiles = user:
      lib.pipe (builtins.readDir (self + "/keys")) [
        builtins.attrNames
        (lib.filter (file: lib.hasPrefix "${user}_" file && lib.hasSuffix ".pub" file))
        (map (file: self.lib.repoFile "keys/${file}"))
      ];

    # Output paths for CI build planning in a single pure evaluation.
    ciTargets = {
      nixos = lib.mapAttrs (_: cfg: cfg.config.system.build.toplevel.outPath) (self.nixosConfigurations or {});
      devshell = {
        devshell = self.devShells.x86_64-linux.default.outPath;
      };
    };
  };
}
