_: {
  flake.nixosModules.tuned = {
    services.tuned = {
      enable = true;
      ppdSupport = true;
      settings.dynamic_tuning = true;
    };
  };
}
