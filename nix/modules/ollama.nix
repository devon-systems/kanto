_: {
  flake.nixosModules.ollama = {
    services.ollama = {
      enable = true;
      host = "0.0.0.0";
      openFirewall = false;
      environmentVariables = {
        OLLAMA_NO_CLOUD = "1";
      };
    };
  };
}
