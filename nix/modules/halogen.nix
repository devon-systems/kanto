{self, ...}: {
  flake.nixosModules.halogen = {
    config,
    lib,
    pkgs,
    ...
  }: let
    lemonade = config.hardware.amd-npu.lemonade;
    podmanConfig = pkgs.writeText "lemond-containers.conf" ''
      [engine]
      cgroup_manager = "cgroupfs"
      runtime = "crun"
    '';
    reconcile = pkgs.writeShellApplication {
      name = "halogen-reconcile-alias";
      runtimeInputs = [pkgs.python3];
      text = ''exec python3 ${./_halogen.py} reconcile --default-cache-dir ${lib.escapeShellArg "${lemonade.cacheDir}/lemonade"} "$@"'';
    };
    bootstrap = pkgs.writeShellApplication {
      name = "halogen-bootstrap";
      runtimeInputs = [(lemonade.package.override {withDesktopApp = lemonade.desktopApp.enable;}) pkgs.python3];
      text = ''exec python3 ${./_halogen.py} bootstrap --port ${toString lemonade.port} "$@"'';
    };
  in {
    imports = [
      self.nixosModules.lemonade
      self.nixosModules.podman
    ];

    users.users.${lemonade.user}.autoSubUidGidRange = true;

    hardware.amd-npu.strata.modelName = "Qwen3.8-Flash-Next-Strata-Fallback";

    system.build.halogenReconcile = reconcile;
    systemd.services.lemond = {
      path = ["/run/wrappers" config.virtualisation.podman.package pkgs.shadow];
      environment = {
        CONTAINERS_CONF_OVERRIDE = toString podmanConfig;
        XDG_RUNTIME_DIR = "/run/lemond";
      };
      serviceConfig = {
        Delegate = true;
        ExecStartPre = lib.mkAfter ["${reconcile}/bin/halogen-reconcile-alias"];
      };
    };

    systemd.services.lemond-halogen = {
      description = "Reconcile the Halogen backend and model";
      after = ["lemond.service"];
      requires = ["lemond.service"];
      wantedBy = lib.optional lemonade.autoStart "multi-user.target";
      environment.LEMONADE_PORT = toString lemonade.port;
      serviceConfig = {
        Type = "simple";
        User = lemonade.user;
        ExecStart = lib.getExe bootstrap;
      };
    };
  };
}
