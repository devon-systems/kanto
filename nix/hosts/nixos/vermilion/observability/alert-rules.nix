_: {
  flake.nixosModules.vermilion = {config, ...}: let
    alert = {
      name,
      expr,
      duration,
      severity,
      summary,
      description,
    }: {
      alert = name;
      inherit expr;
      for = duration;
      labels = {
        cluster = "kanto";
        inherit severity;
      };
      annotations = {inherit summary description;};
    };
    filesystems = ''job="node",fstype!~"tmpfs|ramfs|devtmpfs|overlay|squashfs|nsfs|fuse.*",mountpoint!~"/(run|var/lib/kubelet)(/.*)?"'';
  in {
    # Sinnoh's Alertmanager on Canalave delivers alerts for every cluster.
    services.prometheus = {
      globalConfig.external_labels.cluster = "kanto";
      alertmanagers = [{static_configs = [{targets = ["canalave.narwhal-snapper.ts.net:3040"];}];}];
      rules = [
        (builtins.toJSON {
          groups = [
            {
              name = "kanto-disk";
              interval = "30s";
              rules = [
                (alert {
                  name = "NodeDiskSpaceLow";
                  expr = ''
                    (node_filesystem_avail_bytes{${filesystems}} / node_filesystem_size_bytes{${filesystems}} < 0.25)
                    and (node_filesystem_readonly{${filesystems}} == 0)
                  '';
                  duration = "15m";
                  severity = "warning";
                  summary = "A Kanto filesystem is running low on space";
                  description = "{{ $labels.instance }} {{ $labels.mountpoint }} has less than 25% available space for 15 minutes. Check model caches, container images, and logs before kubelet evicts pods.";
                })
                (alert {
                  name = "NodeDiskSpaceCritical";
                  expr = ''
                    (node_filesystem_avail_bytes{${filesystems}} / node_filesystem_size_bytes{${filesystems}} < 0.18)
                    and (node_filesystem_readonly{${filesystems}} == 0)
                  '';
                  duration = "5m";
                  severity = "critical";
                  summary = "A Kanto filesystem is approaching kubelet eviction";
                  description = "{{ $labels.instance }} {{ $labels.mountpoint }} has less than 18% available space for five minutes. Free space before kubelet flags DiskPressure.";
                })
                (alert {
                  name = "NodeDiskPressure";
                  expr = ''kube_node_status_condition{job="kube-state-metrics",condition="DiskPressure",status="true"} == 1'';
                  duration = "1m";
                  severity = "critical";
                  summary = "A Kanto Kubernetes node is under disk pressure";
                  description = "Node {{ $labels.node }} has DiskPressure=True. Kubelet will evict pods and block scheduling until free disk space recovers.";
                })
              ];
            }
            {
              name = "kanto-backups";
              interval = "30s";
              rules = [
                (alert {
                  name = "HostBackupFailed";
                  expr = ''restic_backup_last_run_success{job="node"} == 0'';
                  duration = "5m";
                  severity = "warning";
                  summary = "A host backup failed";
                  description = "The latest {{ $labels.backup }} backup on {{ $labels.instance }} failed. Check restic-backups-{{ $labels.backup }}.service and retry after correcting the failure.";
                })
                (alert {
                  name = "HostBackupOverdue";
                  expr = ''time() - (restic_backup_last_success_timestamp_seconds{job="node"} > 0) > 48 * 60 * 60'';
                  duration = "15m";
                  severity = "critical";
                  summary = "A host backup is overdue";
                  description = "The {{ $labels.backup }} backup on {{ $labels.instance }} has not succeeded in over 48 hours. Check its timer and restic service.";
                })
                (alert {
                  name = "HostBackupSuccessMissing";
                  expr = ''
                    restic_backup_job_info{job="node"}
                    unless on (instance, backup)
                    (restic_backup_last_success_timestamp_seconds{job="node"} > 0)
                  '';
                  duration = "48h";
                  severity = "warning";
                  summary = "A host backup has no recorded success";
                  description = "The {{ $labels.backup }} backup on {{ $labels.instance }} has had no valid success timestamp for 48 hours. Check the backup and its metrics reporter.";
                })
                (alert {
                  name = "HostBackupMetricsMissing";
                  expr = ''absent(restic_backup_job_info{job="node"})'';
                  duration = "1h";
                  severity = "warning";
                  summary = "Kanto reports no backup metrics";
                  description = "No restic_backup_job_info series has arrived for an hour, so backup failures would go unnoticed. Check the backup metrics seed unit and the Alloy textfile collector on ${config.networking.hostName}.";
                })
              ];
            }
          ];
        })
      ];
    };
  };
}
