_: {
  flake.nixosModules.vermilion = {
    config,
    lib,
    pkgs,
    ...
  }: let
    modelCache = "/var/lib/lemonade/models/hf/hub";
    gufoCacheDir = "/var/lib/lemonade/gufo-cache";

    mistralRevision = "230bd63684ec5070de38c6feecec8ce2767de429";
    mistralSnapshot = "${modelCache}/models--unsloth--NemoChonk-Nano-95B-A7B-Preview-GGUF/snapshots/${mistralRevision}";
    mistralModelDirectory = "${mistralSnapshot}/UD-Q4_K_XL";
    mistralMain = "${mistralModelDirectory}/NemoChonk-Nano-95B-A7B-Preview-UD-Q4_K_XL-00001-of-00002.gguf";
    mistralShard2 = "${mistralModelDirectory}/NemoChonk-Nano-95B-A7B-Preview-UD-Q4_K_XL-00002-of-00002.gguf";
    mistralMmproj = "${mistralSnapshot}/mmproj-BF16.gguf";
    mistralMtp = "${mistralSnapshot}/mtp-NemoChonk-Nano-95B-A7B-Preview-Q8_0.gguf";

    gufoPkg = pkgs.callPackage ./_gufo.nix {};
    gufoLemondShim = gufoPkg.mkLemondShim {
      servedModelNames = [
        "Mistral-5-Nano-Gufo"
        "user.Mistral-5-Nano-Gufo"
        "Mistral-5-Nano"
        "NemoChonk-Nano-95B-A7B-Preview"
      ];
      # Reserve 16 GiB RAM for k3s and host services while allowing 3 concurrent
      # agent sessions and persisting prompt-cache checkpoints to NVMe.
      extraArgs = [
        "-j"
        "3"
        "--mtp-model"
        mistralMtp
        "--cache-ram-reserve-bytes"
        "17179869184"
        "--cache-disk"
        gufoCacheDir
        "--cache-disk-bytes"
        "34359738368"
      ];
    };
  in {
    # Route Lemonade's unused llamacpp-vulkan slot to Gufo so Mistral-5-Nano-Gufo
    # shares lemond's max_loaded_models = 1 exclusivity with Halogen and ROCm GGUFs.
    environment.etc."lemonade/backends/llamacpp-vulkan".source = "${gufoLemondShim}/bin/llama-server";

    hardware.amd-npu.lemonade = {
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
      customModels = {
        "Qwen3.8-27B-DFlash-GGUF" = {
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

        "Mistral-5-Nano-Gufo" = {
          checkpoints = {
            main = mistralMain;
            mmproj = mistralMmproj;
          };
          source = "local_path";
          recipe = "llamacpp";
          labels = ["chat" "reasoning" "vision" "tool-calling" "mtp"];
          size = 60.3;
          recipe_options = {
            ctx_size = 262144;
            llamacpp_backend = "vulkan";
          };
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
        llamacpp = {
          backend = "rocm";
          vulkan_bin = "/etc/lemonade/backends/llamacpp-vulkan";
        };
      };
    };

    systemd.services.mistral-5-nano-model-download = {
      description = "Download the pinned Mistral 5 Nano UD-Q4_K_XL model";
      after = ["network-online.target"];
      wants = ["network-online.target"];
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "simple";
        User = config.hardware.amd-npu.lemonade.user;
        Restart = "no";
        ExecStart = lib.getExe (pkgs.writeShellApplication {
          name = "mistral-5-nano-model-download";
          runtimeInputs = [pkgs.huggingface-cli];
          text = ''
            if test -f "${mistralMain}" &&
               test -f "${mistralShard2}" &&
               test -f "${mistralMmproj}" &&
               test -f "${mistralMtp}"; then
              exit 0
            fi
            exec hf download unsloth/NemoChonk-Nano-95B-A7B-Preview-GGUF \
              --revision ${mistralRevision} \
              --include 'UD-Q4_K_XL/*' \
              --include 'mmproj-BF16.gguf' \
              --include 'mtp-NemoChonk-Nano-95B-A7B-Preview-Q8_0.gguf' \
              --cache-dir ${modelCache}
          '';
        });
      };
    };

    systemd.tmpfiles.rules = [
      "d ${gufoCacheDir} 0750 ${config.hardware.amd-npu.lemonade.user} ${config.hardware.amd-npu.lemonade.user} -"
    ];

    systemd.services.model-gc = let
      modelGcConfig = pkgs.writeText "vermilion-model-gc.json" (builtins.toJSON {
        hub_dir = modelCache;
        undeclared_max_age_days = 14;
        allowed_repos = {
          "models--unsloth--NemoChonk-Nano-95B-A7B-Preview-GGUF" = {
            pinned_revisions = [mistralRevision];
            allowed_subdirs = ["UD-Q4_K_XL"];
          };
          "models--peonist-ai--halogen-qwen3.8-flash-next" = {};
          "models--unsloth--Qwen3.8-27B-GGUF" = {};
          "models--ggml-org--Qwen3.8-27B-GGUF" = {};
          "models--unsloth--Qwen3.6-35B-A3B-MTP-GGUF" = {};
          "models--unsloth--Muse-Glimmer-30B-GGUF" = {};
        };
        ollama_port = config.services.ollama.port;
        ollama_allowed_models = config.services.ollama.loadModels;
      });
    in {
      description = "Prune superseded Hugging Face snapshots and stale undeclared models";
      serviceConfig = {
        Type = "oneshot";
        User = config.hardware.amd-npu.lemonade.user;
        Nice = 10;
        IOSchedulingClass = "idle";
        ExecStart = "${pkgs.python3}/bin/python3 ${./_model-gc.py} --config ${modelGcConfig}";
      };
    };

    systemd.timers.model-gc = {
      description = "Weekly inference model cache garbage collection";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnCalendar = "weekly";
        Persistent = true;
        RandomizedDelaySec = "2h";
      };
    };
  };
}
