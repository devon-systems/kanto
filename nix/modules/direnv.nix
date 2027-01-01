_: {
  flake.nixosModules.direnv = {
    programs.direnv = {
      enable = true;
      nix-direnv.enable = true;
      silent = true;
    };

    systemd.tmpfiles.rules = ["e /home/aly/.cache/direnv/layouts - - - 30d"];
  };
}
