_: {
  flake.nixosModules.vermilion = {config, ...}: let
    backupDefaults = {
      checkOpts = ["--with-cache" "--read-data-subset=1/30"];
      extraBackupArgs = ["--cleanup-cache"];
      initialize = true;
      passwordFile = config.sops.secrets.restic-password.path;
      rcloneConfigFile = config.sops.secrets.rclone-b2.path;
      pruneOpts = ["--keep-daily 7" "--keep-weekly 4" "--keep-monthly 3"];
      timerConfig = {
        FixedRandomDelay = true;
        OnCalendar = "daily";
        Persistent = true;
        RandomizedDelaySec = "3h";
      };
    };
    telemetryBackup =
      backupDefaults
      // {
        pruneOpts = ["--keep-daily 7" "--keep-weekly 4" "--keep-monthly 12"];
      };
  in {
    # Avoid snapshotting etcd while k3s is restarting during a switch.
    systemd.services.restic-backups-k3s.after = ["k3s.service"];

    services.restic.backups = {
      k3s =
        backupDefaults
        // {
          paths = [
            "/var/lib/rancher/k3s/server/db/snapshots"
            "/var/lib/rancher/k3s/server/cred"
            "/var/lib/rancher/k3s/server/tls"
          ];
          repository = "rclone:b2:aly-backups/kanto/vermilion/k3s";
          backupPrepareCommand = ''
            ${config.services.k3s.package}/bin/k3s etcd-snapshot save &&
            ${config.services.k3s.package}/bin/k3s etcd-snapshot prune --snapshot-retention 5
          '';
        };
      k3s-local-path =
        backupDefaults
        // {
          paths = ["/var/lib/rancher/k3s/storage"];
          repository = "rclone:b2:aly-backups/kanto/vermilion/k3s-local-path";
        };
      lemonade =
        backupDefaults
        // {
          paths = ["/var/lib/lemonade/.config/lemonade"];
          repository = "rclone:b2:aly-backups/kanto/vermilion/lemonade";
        };
      comfyui =
        backupDefaults
        // {
          paths = ["/var/lib/comfyui"];
          exclude = [
            "/var/lib/comfyui/models"
            "/var/lib/comfyui/temp"
          ];
          repository = "rclone:b2:aly-backups/kanto/vermilion/comfyui";
        };
      loki =
        telemetryBackup
        // {
          paths = ["/var/lib/loki"];
          repository = "rclone:b2:aly-backups/kanto/vermilion/loki";
        };
      prometheus =
        telemetryBackup
        // {
          paths = ["/var/lib/prometheus2"];
          repository = "rclone:b2:aly-backups/kanto/vermilion/prometheus";
        };
    };
  };
}
