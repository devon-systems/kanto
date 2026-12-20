{
  inputs,
  self,
  ...
}: {
  flake.nixosModules.backupMetrics = {
    config,
    lib,
    pkgs,
    ...
  }: let
    directory = "/var/lib/kanto-metrics";
    jobs = builtins.attrNames config.services.restic.backups;
    reporter = inputs.dvnpkgs.packages.${pkgs.stdenv.hostPlatform.system}.backup-metrics;
    command = "${lib.getExe reporter} --directory ${directory}";
  in {
    imports = [self.nixosModules.alloy];

    systemd.services = lib.mkMerge [
      (lib.mapAttrs' (job: _:
          lib.nameValuePair "restic-backups-${job}" {
            wants = ["kanto-backup-metrics-start-${job}.service"];
            after = ["kanto-backup-metrics-start-${job}.service"];
            onSuccess = ["kanto-backup-metrics-${job}.service"];
            onFailure = ["kanto-backup-metrics-${job}.service"];
            unitConfig = {
              StartLimitBurst = 2;
              StartLimitIntervalSec = "6h";
            };
            serviceConfig = {
              Restart = "on-failure";
              RestartSec = "2m";
            };
          })
        config.services.restic.backups)
      (lib.listToAttrs (map (job:
          lib.nameValuePair "kanto-backup-metrics-start-${job}" {
            description = "Record backup start for ${job}";
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "-${command} --start ${lib.escapeShellArg job}";
            };
          })
        jobs))
      (lib.listToAttrs (map (job:
          lib.nameValuePair "kanto-backup-metrics-${job}" {
            description = "Publish completed backup result for ${job}";
            serviceConfig = {
              Type = "oneshot";
              ExecStart = "${command} ${lib.escapeShellArg job}";
            };
          })
        jobs))
      {
        kanto-backup-metrics-seed = {
          description = "Initialize backup inventory and recover interrupted results";
          wantedBy = ["multi-user.target"];
          after = ["systemd-tmpfiles-setup.service"];
          before = ["alloy.service"] ++ map (job: "restic-backups-${job}.service") jobs;
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${command} --seed ${lib.escapeShellArgs jobs}";
          };
        };
      }
    ];
  };
}
