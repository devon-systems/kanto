_: {
  flake.nixosModules.headless = {
    systemd.enableEmergencyMode = false;

    # gtk+3 (via tuned) and gtk4 (via whisper-cpp -> sdl3 -> zenity) are pulled transitively.
    system.forbiddenDependenciesRegexes = [
      "chromium"
      "electron"
      "firefox"
      "qtbase"
      "rustc"
      "texlive"
      "webkitgtk"
    ];
  };
}
