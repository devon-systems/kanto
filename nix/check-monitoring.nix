{
  inputs,
  self,
  ...
}: {
  perSystem = {
    lib,
    pkgs,
    system,
    ...
  }: {
    checks = inputs.dvnpkgs.lib.hygiene.mkMonitoringChecks {
      inherit lib pkgs system self;
      alloyK8sConfig = self.lib.repoFile "k8s/alloy/config.alloy";
      prometheusQueryConfig = self.nixosConfigurations.vermilion.config.services.prometheus;
      queryTestFiles = [
        {
          name = "alert-rules.yaml";
          path = self.lib.repoFile "tests/alert-rules.yaml";
        }
      ];
    };
  };
}
