{inputs, ...}: {
  flake.nixosModules.lemonade = {
    config,
    lib,
    pkgs,
    ...
  }: let
    amdAiPkgs = inputs.nix-amd-ai.overlays.default {} pkgs;
  in {
    key = "kanto.nixosModules.lemonade";
    # Import the module directly without nix-amd-ai's nixpkgs overlay so hosts
    # reuse sharedPackageSets instead of re-evaluating nixpkgs via appendOverlays.
    imports = ["${inputs.nix-amd-ai}/modules/amd-npu.nix"];

    nix.settings = {
      extra-substituters = ["https://nix-amd-ai.cachix.org"];
      extra-trusted-public-keys = ["nix-amd-ai.cachix.org-1:F4OU4vw/lV2oiG6SBHZ+nqjl4EFJuqI4X9A7pvaBmhQ="];
    };

    hardware.amd-npu = {
      enable = true;
      enableNPU = false;
      enableFastFlowLM = false;
      enableImageGen = false;
      enableROCm = true;
      llamaCppCpuPackage = lib.mkDefault amdAiPkgs.llama-cpp-cpu;
      llamaCppRocmPackage = lib.mkDefault amdAiPkgs.llama-cpp-rocm;
      whisperCppCpuPackage = lib.mkDefault amdAiPkgs.whisper-cpp-cpu;
      lemonade = {
        package = lib.mkDefault amdAiPkgs.lemonade;
        user = "lemonade";
        cacheDir = "/var/lib/lemonade/models";
        desktopApp.enable = false;
      };
      strata.package = lib.mkDefault amdAiPkgs.strata;
    };

    users.groups.lemonade = {};
    users.users.lemonade = {
      isSystemUser = true;
      group = "lemonade";
      extraGroups = ["render" "video"];
      home = "/var/lib/lemonade";
      createHome = true;
    };

    systemd.tmpfiles.rules = [
      "d /var/lib/lemonade/models/hf 0750 lemonade lemonade -"
      "d /var/lib/lemonade/models/lemonade 0750 lemonade lemonade -"
    ];

    networking.firewall.interfaces.cni0.allowedTCPPorts = [config.hardware.amd-npu.lemonade.port];
  };
}
