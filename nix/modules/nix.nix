_: {
  flake.nixosModules.nix = {lib, ...}: {
    nix.daemonCPUSchedPolicy = "idle";
    nix.settings = {
      connect-timeout = 5;
      download-buffer-size = lib.mkDefault (256 * 1024 * 1024);
      experimental-features = ["nix-command" "flakes"];
      fallback = true;
      http-connections = 64;
      keep-outputs = lib.mkDefault true;
      max-substitution-jobs = 32;

      # Rank cache.nixos.org ahead of Determinate Nix's built-in priority-39
      # install.determinate.systems entry without duplicating cache.nixos.org.
      substituters = lib.mkForce ["https://cache.nixos.org/?priority=35"];

      extra-substituters = [
        "https://install.determinate.systems?priority=50"
        "https://alyraffauf.cachix.org"
        "https://nix-community.cachix.org"
      ];
      extra-trusted-public-keys = [
        "cache.flakehub.com-3:hJuILl5sVK4iKm86JzgdXW12Y2Hwd5G07qKtHTOcDCM="
        "alyraffauf.cachix.org-1:GQVrRGfjTtkPGS8M6y7Ik0z4zLt77O0N25ynv2gWzDM="
        "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
      ];
      max-free = 5 * 1024 * 1024 * 1024;
      min-free = 1024 * 1024 * 1024;
    };

    nix.gc = {
      automatic = true;
      options = lib.mkDefault "--delete-older-than 30d";
      persistent = true;
      randomizedDelaySec = "60min";
    };

    nix.optimise = {
      automatic = true;
      persistent = true;
      randomizedDelaySec = "60min";
    };
  };
}
