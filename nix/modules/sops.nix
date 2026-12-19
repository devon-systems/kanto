{inputs, ...}: {
  flake.nixosModules.sops = {
    key = "kanto.nixosModules.sops";
    imports = [inputs.sops-nix.nixosModules.sops];
    sops.age.sshKeyPaths = ["/etc/ssh/ssh_host_ed25519_key"];
  };
}
