{self, ...}: {
  flake.nixosModules.alloy = {config, ...}: {
    key = "kanto.nixosModules.alloy";
    imports = [self.nixosModules.tailscale];

    systemd.tmpfiles.rules = ["d /var/lib/kanto-metrics 0755 root root -"];

    services.alloy = {
      enable = true;
      extraFlags = [
        "--storage.path=/var/lib/alloy/data-alloy"
        "--server.http.listen-addr=127.0.0.1:12345"
        "--disable-reporting"
      ];
    };

    environment.etc."alloy/config.alloy".text = import ./_config.nix {
      hostName = config.networking.hostName;
      server =
        if config.services.prometheus.enable && config.services.loki.enable
        then "127.0.0.1"
        else "vermilion.narwhal-snapper.ts.net";
      cominPort =
        if config.services.comin.enable or false
        then config.services.comin.exporter.port
        else null;
    };
  };
}
