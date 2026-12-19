{self, ...}: {
  flake.nixosModules.tailscale = {config, ...}: {
    key = "kanto.nixosModules.tailscale";
    imports = [self.nixosModules.sops];

    sops.secrets.tailscale-auth-key.sopsFile = self.lib.repoFile "secrets/tailscale.yaml";
    services.tailscale = {
      enable = true;
      authKeyFile = config.sops.secrets.tailscale-auth-key.path;
      openFirewall = true;
      # Keep the host's port policy under NixOS firewall control.
      extraUpFlags = ["--ssh" "--accept-routes=false" "--netfilter-mode=off"];
    };

    networking.firewall.interfaces.${config.services.tailscale.interfaceName}.allowedTCPPorts = [22];
  };
}
