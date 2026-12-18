{inputs, ...}: {
  flake.nixosModules.lemonade = {config, ...}: {
    imports = [inputs.nix-amd-ai.nixosModules.default];

    nix.settings = {
      substituters = ["https://nix-amd-ai.cachix.org"];
      trusted-public-keys = ["nix-amd-ai.cachix.org-1:F4OU4vw/lV2oiG6SBHZ+nqjl4EFJuqI4X9A7pvaBmhQ="];
    };

    hardware.amd-npu = {
      enable = true;
      enableNPU = false;
      enableFastFlowLM = false;
      enableImageGen = false;
      enableROCm = true;
      gpuTarget = "gfx1151";
      lemonade = {
        user = "lemonade";
        cacheDir = "/var/lib/lemonade/models";
        desktopApp.enable = false;
        host = "0.0.0.0";
        port = 13305;
        autoStart = true;
        flashAttn = "on";
        allowedOrigins = ["https://openwebui.narwhal-snapper.ts.net"];
        models = [
          "Muse-Glimmer-30B-GGUF"
          "Qwen3.6-35B-A3B-MTP-GGUF"
          "user.Qwen3.8-27B-DFlash-GGUF"
        ];
        customModels."Qwen3.8-27B-DFlash-GGUF" = {
          checkpoints = {
            main = "unsloth/Qwen3.8-27B-GGUF:Qwen3.8-27B-UD-Q4_K_XL.gguf";
            mmproj = "unsloth/Qwen3.8-27B-GGUF:mmproj-F16.gguf";
            draft = "ggml-org/Qwen3.8-27B-GGUF:dflash-Qwen3.8-27B-Q8_0.gguf";
          };
          recipe = "llamacpp";
          labels = ["chat" "reasoning" "vision" "tool-calling" "dflash"];
          recipe_options = {
            ctx_size = 65536;
            llamacpp_args = "--spec-draft-n-max 3";
          };
        };
        recipeOptions = {
          "builtin.Muse-Glimmer-30B-GGUF" = {
            ctx_size = 65536;
            llamacpp_args = "--spec-draft-n-max 3";
          };
          "builtin.Qwen3.6-35B-A3B-MTP-GGUF".ctx_size = 65536;
        };
        settings = {
          max_loaded_models = 1;
          auto_evict = false;
          global_timeout = 0;
          auto_update_models = false;
          auto_check_model_updates = true;
          telemetry.enabled = false;
          llamacpp.backend = "rocm";
        };
      };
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
