_: {
  flake.nixosModules.shellTools = {pkgs, ...}: {
    environment.systemPackages = with pkgs; [
      age
      duf
      dust
      jq
      just
      ripgrep
      tmux
    ];
  };
}
