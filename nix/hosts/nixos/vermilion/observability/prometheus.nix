_: {
  flake.nixosModules.vermilion = {config, ...}: let
    localScrape = job: port: {
      job_name = job;
      static_configs = [
        {
          targets = ["127.0.0.1:${toString port}"];
          labels = {
            instance = config.networking.hostName;
            host = config.networking.hostName;
            os = "linux";
          };
        }
      ];
      relabel_configs = [
        {
          target_label = "cluster";
          replacement = "kanto";
        }
      ];
    };
  in {
    services.prometheus = {
      enable = true;
      port = 3020;
      retentionTime = "30d";
      extraFlags = [
        "--web.enable-remote-write-receiver"
        "--storage.tsdb.retention.size=20GB"
      ];
      globalConfig = {
        scrape_interval = "30s";
        evaluation_interval = "30s";
      };
      scrapeConfigs = [
        (localScrape "lemonade" config.hardware.amd-npu.lemonade.port)
        (localScrape "prometheus" config.services.prometheus.port)
        (localScrape "loki" config.services.loki.configuration.server.http_listen_port)
      ];
    };
  };
}
