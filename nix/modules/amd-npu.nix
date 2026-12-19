{inputs, ...}: {
  flake.nixosModules.amdNpu = {
    lib,
    pkgs,
    ...
  }: let
    amdAiPkgs = inputs.nix-amd-ai.overlays.default {} pkgs;
  in {
    key = "kanto.nixosModules.amdNpu";
    # Import the module directly without nix-amd-ai's nixpkgs overlay so hosts
    # reuse sharedPackageSets instead of re-evaluating nixpkgs via appendOverlays.
    imports = ["${inputs.nix-amd-ai}/modules/amd-npu.nix"];

    nix.settings = {
      extra-substituters = ["https://nix-amd-ai.cachix.org"];
      extra-trusted-public-keys = ["nix-amd-ai.cachix.org-1:F4OU4vw/lV2oiG6SBHZ+nqjl4EFJuqI4X9A7pvaBmhQ="];
    };

    hardware.amd-npu = {
      enable = lib.mkDefault false;
      enableNPU = false;
      enableFastFlowLM = false;
      enableImageGen = false;
      enableROCm = lib.mkDefault true;
      llamaCppCpuPackage = lib.mkDefault amdAiPkgs.llama-cpp-cpu;
      llamaCppRocmPackage = lib.mkDefault amdAiPkgs.llama-cpp-rocm;
      whisperCppCpuPackage = lib.mkDefault amdAiPkgs.whisper-cpp-cpu;
      lemonade.package = lib.mkDefault amdAiPkgs.lemonade;
    };
  };
}
