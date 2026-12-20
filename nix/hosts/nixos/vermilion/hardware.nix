_: {
  flake.nixosModules.vermilion = {pkgs, ...}: {
    environment.systemPackages = [pkgs.nvtop];

    hardware.amd-npu = {
      gpuTarget = "gfx1151";
      gpuMemory.ttmSizeGiB = 96;
    };
    hardware.cpu.amd.updateMicrocode = true;
    hardware.graphics.enable = true;
  };
}
