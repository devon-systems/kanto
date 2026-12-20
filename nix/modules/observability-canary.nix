_: {
  flake.nixosModules.observabilityCanary = {
    lib,
    pkgs,
    ...
  }: let
    canary = pkgs.writeShellApplication {
      name = "observability-canary";
      runtimeInputs = [pkgs.coreutils];
      text = ''
        echo "observability_canary timestamp=$(date +%s)"
      '';
    };
  in {
    systemd.services.observability-canary = {
      description = "Emit a log collection heartbeat";
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe canary;
      };
    };
    systemd.timers.observability-canary = {
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "1m";
        OnUnitActiveSec = "1m";
      };
    };
  };
}
