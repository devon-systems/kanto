{inputs, ...}: {
  flake.nixosModules.comin = {lib, ...}: {
    imports = [inputs.comin.nixosModules.comin];
    services.comin = {
      enable = true;
      exporter = {
        listen_address = "127.0.0.1";
        port = 4243;
      };
      remotes = [
        {
          name = "origin";
          url = "https://github.com/devon-systems/kanto.git";
          branches.main.name = "master";
          poller.period = 600;
        }
      ];
    };

    systemd.services.comin = {
      environment.NIX_CONFIG = lib.mkDefault "eval-cores = 0";
      serviceConfig = {
        IOSchedulingClass = lib.mkDefault "idle";
        MemoryHigh = lib.mkDefault "50%";
        Nice = lib.mkDefault 10;
      };
    };
  };
}
