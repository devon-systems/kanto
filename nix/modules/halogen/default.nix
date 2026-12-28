{self, ...}: {
  flake.nixosModules.halogen = {
    config,
    lib,
    pkgs,
    ...
  }: let
    lemonade = config.hardware.amd-npu.lemonade;
    realPodman = "${config.virtualisation.podman.package}/bin/podman";
    halogenImage = "ghcr.io/peonist-ai/halogen-flash-server:0.25.0@sha256:b6811d911183d85006443a6d91d59d6735441db6ce68ccd11a73a23eb1079525";
    halogenCacheDir = "${config.users.users.${lemonade.user}.home}/halogen-cache";

    podmanConfig = pkgs.writeText "lemond-containers.conf" ''
      [engine]
      cgroup_manager = "cgroupfs"
      runtime = "crun"
    '';

    podmanEnvironment = {
      CONTAINERS_CONF_OVERRIDE = toString podmanConfig;
      XDG_RUNTIME_DIR = "/run/lemond";
    };

    # Lemonade launches Halogen with a fixed six-variable allowlist and omits
    # --ipc=host and --ulimit memlock=-1:-1. Wrapping podman for lemond keeps
    # Lemonade's max_loaded_models=1 lifecycle intact while applying tested
    # lossless multi-user and NVMe disk-cache settings. stop_timeout_seconds
    # stays under Lemonade's 40s podman-stop subprocess deadline.
    podmanRewriteConfig = pkgs.writeText "halogen-podman.json" (builtins.toJSON {
      image_ref = halogenImage;
      cache_dir_host = halogenCacheDir;
      stop_timeout_seconds = 30;
      extra_env = {
        HALOGEN_KV_SLOTS = "8";
        HALOGEN_KV_POOL_POSITIONS = "786432";
        HALOGEN_POOL_RESERVE = "2048";
        HALOGEN_CACHE_ENTRIES = "128";
        HALOGEN_CACHE_BRANCHES = "4";
        HALOGEN_CACHE_DIR = "/cache";
        HALOGEN_CACHE_DISK_GIB = "64";
        HALOGEN_CACHE_PRUNE_OLD = "1";
        HALOGEN_WEIGHTS_LOCK = "1";
        HALOGEN_NGRAM_PREWARM = "1";
        HALOGEN_MAX_THINKING_TOKENS = "4096";
        HALOGEN_TEMPERATURE = "1.0";
        HALOGEN_TOP_P = "0.95";
        HALOGEN_TOP_K = "20";
      };
    });

    halogenPodman = pkgs.writeShellApplication {
      name = "podman";
      runtimeInputs = [pkgs.python3];
      text = ''exec python3 ${./_halogen.py} podman --real-podman ${lib.escapeShellArg realPodman} --config ${lib.escapeShellArg (toString podmanRewriteConfig)} -- "$@"'';
    };

    reconcile = pkgs.writeShellApplication {
      name = "halogen-reconcile-alias";
      runtimeInputs = [pkgs.python3];
      text = ''exec python3 ${./_halogen.py} reconcile --default-cache-dir ${lib.escapeShellArg "${lemonade.cacheDir}/lemonade"} "$@"'';
    };

    bootstrap = pkgs.writeShellApplication {
      name = "halogen-bootstrap";
      runtimeInputs = [
        (lemonade.package.override {withDesktopApp = lemonade.desktopApp.enable;})
        pkgs.python3
      ];
      text = ''exec python3 ${./_halogen.py} bootstrap --port ${toString lemonade.port} --image ${lib.escapeShellArg halogenImage} --podman-bin ${lib.escapeShellArg realPodman} "$@"'';
    };
  in {
    imports = [
      self.nixosModules.lemonade
      self.nixosModules.podman
    ];

    # Keep mlocked Halogen weights (HALOGEN_WEIGHTS_LOCK=1) out of kernel
    # compaction so the GPU driver does not evict queues under page-cache load.
    boot.kernel.sysctl."vm.compact_unevictable_allowed" = 0;

    users.users.${lemonade.user}.autoSubUidGidRange = true;

    systemd.tmpfiles.rules = [
      "d ${halogenCacheDir} 0750 ${lemonade.user} ${lemonade.user} -"
    ];

    system.build.halogenReconcile = reconcile;
    systemd.services.lemond = {
      # Prepend the wrapper ahead of /run/current-system/sw so Lemonade invokes
      # it instead of the bare podman binary.
      path = lib.mkBefore [halogenPodman "/run/wrappers" pkgs.shadow];
      environment = podmanEnvironment;
      serviceConfig = {
        Delegate = true;
        # Signal lemond first so it stops Halogen cleanly via podman stop
        # (flushing the NVMe prompt cache on SIGTERM) instead of systemd
        # signaling the container directly alongside lemond.
        KillMode = "mixed";
        TimeoutStopSec = "45s";
        ExecStartPre = lib.mkAfter ["${reconcile}/bin/halogen-reconcile-alias"];
      };
    };

    systemd.services.lemond-halogen = {
      description = "Reconcile the Halogen backend and model";
      after = ["lemond.service"];
      requires = ["lemond.service"];
      wantedBy = lib.optional lemonade.autoStart "multi-user.target";
      path = ["/run/wrappers" pkgs.shadow];
      environment =
        podmanEnvironment
        // {
          LEMONADE_PORT = toString lemonade.port;
        };
      serviceConfig = {
        Type = "simple";
        User = lemonade.user;
        ExecStart = lib.getExe bootstrap;
      };
    };
  };
}
