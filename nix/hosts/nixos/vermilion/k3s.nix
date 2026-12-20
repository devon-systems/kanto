_: {
  flake.nixosModules.vermilion = {
    config,
    lib,
    pkgs,
    ...
  }: let
    tailscaleIp = "100.104.253.33";
    tailscaleIface = config.services.tailscale.interfaceName;
  in {
    services.k3s = {
      role = "server";
      clusterInit = true;
      nodeLabel = ["kanto.narwhal-snapper-ts.net/workload=inference"];
      disable = ["traefik" "servicelb"];
      extraFlags = [
        "--node-ip=${tailscaleIp}"
        "--advertise-address=${tailscaleIp}"
        "--flannel-iface=enp191s0"
        "--tls-san=vermilion.narwhal-snapper.ts.net"
        "--kube-controller-manager-arg=terminated-pod-gc-threshold=10"
      ];
      extraKubeletConfig = {
        systemReserved = {
          cpu = "4";
          memory = "96Gi";
        };
        kubeReserved = {
          cpu = "500m";
          memory = "1Gi";
        };
        evictionHard = {
          "memory.available" = "1Gi";
          "nodefs.available" = "10%";
          "imagefs.available" = "15%";
          "nodefs.inodesFree" = "5%";
        };
      };
    };

    systemd.services.k3s = let
      waitForTailscale = pkgs.writeShellApplication {
        name = "k3s-wait-tailscale";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.gnugrep
          pkgs.iproute2
        ];
        text = ''
          for ((attempt = 1; attempt <= 60; attempt++)); do
            if ip -4 addr show dev ${lib.escapeShellArg tailscaleIface} | grep -qF " ${tailscaleIp}/"; then
              exit 0
            fi
            sleep 1
          done
          echo "Timed out waiting for ${tailscaleIp} on ${tailscaleIface}" >&2
          exit 1
        '';
      };
    in {
      after = ["tailscaled.service"];
      wants = ["tailscaled.service"];
      serviceConfig.ExecStartPre = lib.getExe waitForTailscale;
    };

    systemd.tmpfiles.rules = ["d /var/lib/rancher/k3s/storage 0755 root root -"];

    # Expose cluster API and local inference services only to k3s pods over cni0.
    networking.firewall.interfaces = {
      cni0.allowedTCPPorts = [
        6443
        config.hardware.amd-npu.lemonade.port
        config.services.comfyui.port
        config.services.ollama.port
      ];
      ${tailscaleIface}.allowedTCPPorts = [6443];
    };
  };
}
