_: {
  flake.nixosModules.comfyui = {
    config,
    lib,
    pkgs,
    ...
  }: let
    modelManifest = pkgs.writeText "comfyui-models.json" (builtins.toJSON (import ./_models.nix));
    fetchModels = pkgs.writeShellApplication {
      name = "comfyui-fetch-models";
      runtimeInputs = [pkgs.curl pkgs.python3];
      text = ''exec python3 ${./_fetch-models.py} "$@"'';
    };
  in {
    services.comfyui = {
      enable = true;
      listen = ["0.0.0.0"];
    };

    users.users.comfyui.extraGroups = ["render" "video"];

    systemd.services.comfyui-models = {
      description = "Download ComfyUI models";
      wantedBy = ["multi-user.target"];
      wants = ["network-online.target"];
      after = ["network-online.target" "comfyui.service"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        User = "comfyui";
        Group = "comfyui";
        StateDirectory = "comfyui";
        StateDirectoryMode = "0700";
        TimeoutStartSec = "infinity";
        ExecStart = "${lib.getExe fetchModels} ${modelManifest} ${lib.escapeShellArg "${config.services.comfyui.dataDir}/models"}";
      };
    };

    systemd.services.comfyui = let
      installWorkflows = pkgs.writeShellApplication {
        name = "comfyui-install-workflows";
        runtimeInputs = [pkgs.coreutils];
        text = ''
          install -Dm644 ${./workflows/z-image-turbo.json} ${lib.escapeShellArg "${config.services.comfyui.dataDir}/user/default/workflows/z-image-turbo.json"}
          install -Dm644 ${./workflows/krea2-turbo.json} ${lib.escapeShellArg "${config.services.comfyui.dataDir}/user/default/workflows/krea2-turbo.json"}
        '';
      };
    in {
      serviceConfig.ExecStartPre = lib.mkAfter [(lib.getExe installWorkflows)];
    };
  };
}
