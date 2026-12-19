_: {
  perSystem = {pkgs, ...}: {
    treefmt.config = {
      programs = {
        actionlint.enable = pkgs.stdenv.hostPlatform.isLinux;
        alejandra.enable = true;
        deadnix.enable = true;
        opa.enable = pkgs.stdenv.hostPlatform.isLinux;
        prettier.enable = true;
        ruff-check.enable = true;
        ruff-format.enable = true;
        shellcheck.enable = true;
        shfmt.enable = true;
        statix.enable = true;
        yamllint = {
          enable = true;
          settings.rules = {
            anchors = {forbid-undeclared-aliases = true;};
            key-duplicates = "enable";
          };
        };
      };

      settings.excludes = [
        "secrets/**"
        "k8s/flux-system/gotk-components.yaml"
        "**/facter.json"
      ];
    };
  };
}
