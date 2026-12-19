{
  inputs,
  self,
  sharedPackageSets,
  ...
}: {
  perSystem = {
    lib,
    pkgs,
    system,
    ...
  }: {
    checks = inputs.dvnpkgs.lib.hygiene.mkModuleChecks {
      repoPrefix = "kanto";
      inherit self inputs lib pkgs system sharedPackageSets;
      flakeNixPath = ../flake.nix;
      secretsDir = ../secrets;
      keysDir = ../keys;
      stubHostName = "vermilion";
      metricsDir = "/var/lib/kanto-metrics";
      metricsScraper = "alloy";
      requireMetricsTmpfiles = true;
      hostScopedCaches = ["https://nix-amd-ai.cachix.org"];
      extraNixosStubModules = name:
        lib.optional (name == "strata") {
          hardware.amd-npu.gpuTarget = lib.mkDefault "gfx1151";
        };
    };
  };
}
