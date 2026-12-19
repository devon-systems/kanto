_: {
  flake.nixosModules.networkmanager = {
    key = "kanto.nixosModules.networkmanager";
    networking.networkmanager.enable = true;
    # Prevent nixos-facter from enabling per-interface dhcpcd alongside NetworkManager.
    hardware.facter.detected.dhcp.enable = false;
  };
}
