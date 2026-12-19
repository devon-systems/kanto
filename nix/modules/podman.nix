_: {
  flake.nixosModules.podman = {
    key = "kanto.nixosModules.podman";
    virtualisation.podman.enable = true;
  };
}
