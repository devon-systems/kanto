_: {
  flake.nixosModules.vermilion = {
    config,
    lib,
    pkgs,
    ...
  }: {
    assertions = [
      {
        assertion = lib.versionAtLeast config.boot.kernelPackages.kernel.version "6.18.4";
        message = "Strix Halo requires the KFD fixes in Linux 6.18.4 or newer.";
      }
    ];

    boot.kernelPackages = pkgs.linuxPackages_latest;

    # Vermilion disables the NPU (hardware.amd-npu.enableNPU = false) and runs
    # as a headless server without untrusted USB4/PCIe peripherals. Disabling
    # AMD IOMMU gives up hardware DMA isolation and NPU support in exchange for
    # ~4% higher prefill and decode throughput over Linux's Translated default.
    boot.kernelParams = ["amd_iommu=off"];
  };
}
