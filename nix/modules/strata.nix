{self, ...}: {
  flake.nixosModules.strata = {
    imports = [self.nixosModules.lemonade];

    hardware.amd-npu.strata = {
      enable = true;
      quant = "UD-IQ4_XS";
      profile = "fast";
      contextSize = 262144;
      vision.enable = true;
      sampling = {
        temperature = 0.6;
        top_p = 0.95;
        top_k = 20;
      };
      extraArgs = [
        "--batch"
        "3"
        "--batch-mtp"
        "--prefill"
        "16384"
        "--prompt-cache"
        "6"
        "--conversation-cache-mib"
        "24576"
        "--conversation-cache-slots"
        "32"
        "--conversation-cache-min-tokens"
        "2048"
        "--conversation-cache-min-free-mib"
        "8192"
        "--kv-resident"
        "32768"
      ];
      expertCache = 14000;
    };

    systemd.services.lemond.environment.STRATA_PREFILL_STREAM_MIN = "128";
  };
}
