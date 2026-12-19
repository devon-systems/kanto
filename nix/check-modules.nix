{
  inputs,
  self,
  sharedPackageSets,
  ...
}: {
  perSystem = {
    lib,
    pkgs,
    system,
    ...
  }: let
    repoPrefix = "kanto";
    selfPrefix = "${toString self}/";
    viaMarker = ", via option flake.";
    moduleClasses = [
      "nixosModules"
      "darwinModules"
      "homeModules"
      "systemModules"
    ];

    stubArgs = {
      config = {};
      inherit lib pkgs;
      options = {};
    };

    applyModule = module:
      if builtins.isFunction module
      then module stubArgs
      else module;

    # Unwrap flake-parts deferredModule containers until we hit file-tagged definitions.
    collectDefinitions = module:
      if builtins.isAttrs module && lib.hasInfix viaMarker (module._file or "")
      then [module]
      else if builtins.isAttrs module && (module ? imports)
      then lib.concatMap collectDefinitions module.imports
      else [];

    extractSelfTarget = module: let
      defs = collectDefinitions module;
      selfDefs = builtins.filter (def: lib.hasPrefix selfPrefix (def._file or "")) defs;
    in
      if selfDefs != []
      then lib.last (lib.splitString viaMarker (builtins.head selfDefs)._file)
      else null;

    homeManagerImportsOf = body: let
      homeManager = body.home-manager or (body.config.home-manager or {});
      users = homeManager.users or {};
      extractUserImports = user: let
        applied = applyModule user;
      in
        if builtins.isAttrs applied
        then applied.imports or []
        else [];
    in
      if builtins.isAttrs users
      then lib.concatMap extractUserImports (builtins.attrValues users)
      else [];

    # Stop at exported self modules, external flake modules, paths, and strings.
    # Recurse only into local helper modules defined inline within the same feature.
    collectSelfTargets = module: let
      target = extractSelfTarget module;
      defs = collectDefinitions module;
      isExternal =
        builtins.isPath module
        || builtins.isString module
        || defs != []
        || (builtins.isAttrs module && (module ? _file) && !(lib.hasPrefix selfPrefix (toString module._file)));
    in
      if target != null
      then [target]
      else if isExternal
      then []
      else let
        body = applyModule module;
      in
        if builtins.isAttrs body
        then lib.concatMap collectSelfTargets ((body.imports or []) ++ homeManagerImportsOf body)
        else [];

    inspectModule = class: name: module: let
      defs = collectDefinitions module;
      inspectDefinition = def: let
        file = lib.removePrefix selfPrefix (def._file or "<unknown>");
        bodies = map applyModule (def.imports or []);
        keys = builtins.filter (key: key != null) (map (body: body.key or null) bodies);
        hasOptions = lib.any (body: builtins.isAttrs body && (body ? options)) bodies;
        targets = lib.unique (lib.concatMap (body:
            lib.concatMap collectSelfTargets ((body.imports or []) ++ homeManagerImportsOf body))
          bodies);
      in {
        inherit file hasOptions keys targets;
      };
      inspected = map inspectDefinition defs;
    in {
      id = "${class}.${name}";
      defFiles = map (entry: entry.file) inspected;
      hasOptions = lib.any (entry: entry.hasOptions) inspected;
      keys = lib.concatMap (entry: entry.keys) inspected;
      missingKeyFiles = map (entry: entry.file) (builtins.filter (entry: entry.keys == []) inspected);
      importedTargets = lib.unique (lib.concatMap (entry: entry.targets) inspected);
    };

    allModules =
      lib.concatMap (
        class: lib.mapAttrsToList (inspectModule class) (self.${class} or {})
      )
      moduleClasses;

    modulesById = builtins.listToAttrs (map (entry: lib.nameValuePair entry.id entry) allModules);

    featureModules =
      builtins.filter (
        entry: entry.defFiles != [] && lib.all (file: lib.hasPrefix "nix/modules/" file) entry.defFiles
      )
      allModules;

    importedTargets = lib.unique (lib.concatMap (entry: entry.importedTargets) featureModules);
    optionProviderIds = map (entry: entry.id) (builtins.filter (entry: entry.hasOptions) featureModules);
    requiredKeyTargets = lib.unique (importedTargets ++ optionProviderIds);

    missingKeyFailures =
      lib.concatMap (
        target:
          map (file: "missing key on provider ${target} (${file})")
          (modulesById.${target}.missingKeyFiles or ["<unknown module>"])
      )
      requiredKeyTargets;

    allKeys =
      lib.concatMap (
        entry:
          map (key: {
            inherit (entry) id;
            inherit key;
          })
          entry.keys
      )
      featureModules;

    keyCounts =
      lib.foldl' (
        acc: entry: acc // {${entry.key} = (acc.${entry.key} or 0) + 1;}
      ) {}
      allKeys;

    duplicateKeyFailures = map (
      key: "duplicate module key: ${key}"
    ) (builtins.attrNames (lib.filterAttrs (_: count: count > 1) keyCounts));

    badFormatKeyFailures =
      map (
        entry: "invalid key format on ${entry.id}: ${entry.key} (expected ${repoPrefix}.${entry.id} or ${repoPrefix}.${entry.id}.*)"
      ) (builtins.filter (
          entry: !(entry.key == "${repoPrefix}.${entry.id}" || lib.hasPrefix "${repoPrefix}.${entry.id}." entry.key)
        )
        allKeys);

    moduleKeyFailures = missingKeyFailures ++ duplicateKeyFailures ++ badFormatKeyFailures;

    findDuplicates = list: let
      counts =
        lib.foldl' (
          acc: item: acc // {${item} = (acc.${item} or 0) + 1;}
        ) {}
        list;
    in
      builtins.attrNames (lib.filterAttrs (_: count: count > 1) counts);

    checkList = label: list: let
      dupes = findDuplicates list;
    in
      lib.optional (dupes != []) "${label}: duplicate entries (${lib.concatStringsSep ", " dupes})";

    checkHomeUsers = prefix: cfg:
      if cfg ? home-manager
      then
        lib.concatLists (lib.mapAttrsToList (user: userCfg:
            (lib.optionals (userCfg ? sops) (checkList "${prefix}.home-manager.users.${user}.sops.age.sshKeyPaths" userCfg.sops.age.sshKeyPaths))
            ++ checkList "${prefix}.home-manager.users.${user}.home.sessionPath" userCfg.home.sessionPath)
          cfg.home-manager.users)
      else [];

    nixosDedupFailures = lib.concatLists (lib.mapAttrsToList (hostName: host: let
        cfg = host.config;
        prefix = "nixosConfigurations.${hostName}";
      in
        (lib.optionals (cfg ? sops) (checkList "${prefix}.sops.age.sshKeyPaths" cfg.sops.age.sshKeyPaths))
        ++ (lib.optionals (cfg ? networking && cfg.networking ? firewall) (checkList "${prefix}.networking.firewall.trustedInterfaces" cfg.networking.firewall.trustedInterfaces))
        ++ checkHomeUsers prefix cfg)
      (self.nixosConfigurations or {}));

    darwinDedupFailures = lib.concatLists (lib.mapAttrsToList (hostName: host: let
        cfg = host.config;
        prefix = "darwinConfigurations.${hostName}";
      in
        (lib.optionals (cfg ? sops) (checkList "${prefix}.sops.age.sshKeyPaths" cfg.sops.age.sshKeyPaths))
        ++ (lib.optionals (cfg ? homebrew) (
          checkList "${prefix}.homebrew.brews" (map (brew: brew.name) cfg.homebrew.brews)
          ++ checkList "${prefix}.homebrew.casks" (map (cask: cask.name) cfg.homebrew.casks)
        ))
        ++ checkHomeUsers prefix cfg)
      (self.darwinConfigurations or {}));

    systemDedupFailures = lib.concatLists (lib.mapAttrsToList (hostName: host: let
        cfg = host.config;
        prefix = "systemConfigs.${hostName}";
      in
        checkHomeUsers prefix cfg)
      (self.systemConfigs or {}));

    hostDedupFailures = nixosDedupFailures ++ darwinDedupFailures ++ systemDedupFailures;

    manualSecrets = [
      "flux-age.yaml"
    ];

    sopsFilesFromCfg = cfg: let
      ownFiles =
        if cfg ? sops && cfg.sops ? secrets
        then lib.mapAttrsToList (_: secret: secret.sopsFile or null) cfg.sops.secrets
        else [];
      homeFiles =
        if cfg ? home-manager && cfg.home-manager ? users
        then lib.concatLists (lib.mapAttrsToList (_: sopsFilesFromCfg) cfg.home-manager.users)
        else [];
    in
      map toString (builtins.filter (path: path != null) (ownFiles ++ homeFiles));

    referencedSopsFiles = lib.unique (lib.concatLists (
      lib.mapAttrsToList (_: host: sopsFilesFromCfg host.config) (self.nixosConfigurations or {})
      ++ lib.mapAttrsToList (_: host: sopsFilesFromCfg host.config) (self.darwinConfigurations or {})
      ++ lib.mapAttrsToList (_: host: sopsFilesFromCfg host.config) (self.systemConfigs or {})
      ++ lib.mapAttrsToList (_: home: sopsFilesFromCfg home.config) (self.homeConfigurations or {})
    ));

    secretEntries = builtins.attrNames (lib.filterAttrs (_: kind: kind == "regular") (builtins.readDir ../secrets));
    secretRefFailures =
      map (name: "secrets/${name}: not referenced by any host or Home Manager config") (
        builtins.filter (
          name:
            !(builtins.elem name manualSecrets)
            && !(builtins.elem (toString (self.lib.repoFile "secrets/${name}")) referencedSopsFiles)
        )
        secretEntries
      );

    nixosOverlayFailures = lib.concatLists (lib.mapAttrsToList (hostName: host: let
        count = builtins.length (host.config.nixpkgs.overlays or []);
      in
        lib.optional (count != 0)
        "nixosConfigurations.${hostName}: nixpkgs.overlays must be empty to share sharedPackageSets (found ${toString count})")
      (self.nixosConfigurations or {}));

    darwinOverlayFailures = lib.concatLists (lib.mapAttrsToList (hostName: host: let
        count = builtins.length (host.config.nixpkgs.overlays or []);
      in
        lib.optional (count != 0)
        "darwinConfigurations.${hostName}: nixpkgs.overlays must be empty to share sharedPackageSets (found ${toString count})")
      (self.darwinConfigurations or {}));

    hostEvalHygieneFailures = nixosOverlayFailures ++ darwinOverlayFailures;

    stripCacheUrl = url: lib.removeSuffix "/" (builtins.head (lib.splitString "?" url));
    extractCachePriority = url: let
      match = builtins.match ".*[?&]priority=([0-9]+).*" url;
    in
      if match == null
      then null
      else lib.toInt (builtins.head match);

    slowCaches = [
      "https://cache.numtide.com"
      "https://install.determinate.systems"
    ];
    hostScopedCaches = [
      "https://nix-amd-ai.cachix.org"
    ];

    flakeExtraSubstituters = ((import ../flake.nix).nixConfig or {}).extra-substituters or [];
    sharedFlakeCacheBases = builtins.filter (base: !(builtins.elem base hostScopedCaches)) (map stripCacheUrl flakeExtraSubstituters);

    checkSlowCachePriority = label: urls:
      lib.concatMap (url: let
        base = stripCacheUrl url;
        prio = extractCachePriority url;
      in
        lib.optional (builtins.elem base slowCaches && (prio == null || prio < 45))
        "${label}: slow cache ${url} must set ?priority=45 or higher")
      urls;

    flakeSubstituterFailures = checkSlowCachePriority "flake.nix nixConfig.extra-substituters" flakeExtraSubstituters;

    nixosSubstituterFailures = lib.concatLists (lib.mapAttrsToList (hostName: host: let
        settings = host.config.nix.settings or {};
        primarySubs = settings.substituters or [];
        extraSubs = settings.extra-substituters or [];
        extraBases = map stripCacheUrl extraSubs;
        prefix = "nixosConfigurations.${hostName}.nix.settings";
        primaryOk =
          builtins.length primarySubs
          == 1
          && stripCacheUrl (builtins.head primarySubs) == "https://cache.nixos.org"
          && (let
            prio = extractCachePriority (builtins.head primarySubs);
          in
            prio != null && prio < 39);
      in
        (lib.optional (!primaryOk)
          "${prefix}.substituters: expected only cache.nixos.org with ?priority<39, got ${lib.concatStringsSep ", " primarySubs}")
        ++ checkSlowCachePriority "${prefix}.extra-substituters" extraSubs
        ++ lib.concatMap (
          base:
            lib.optional (!(builtins.elem base extraBases))
            "${prefix}.extra-substituters: missing shared flake cache ${base}"
        )
        sharedFlakeCacheBases)
      (self.nixosConfigurations or {}));

    allHostExtraCacheBases = lib.unique (lib.concatLists (lib.mapAttrsToList (
        _: host: map stripCacheUrl (host.config.nix.settings.extra-substituters or [])
      )
      (self.nixosConfigurations or {})));

    unusedHostScopedCacheFailures =
      lib.concatMap (
        base:
          lib.optional (!(builtins.elem base allHostExtraCacheBases))
          "host-scoped cache ${base} is not configured on any NixOS host"
      )
      hostScopedCaches;

    substituterHygieneFailures =
      flakeSubstituterFailures
      ++ nixosSubstituterFailures
      ++ unusedHostScopedCacheFailures;

    isLinux = lib.hasSuffix "-linux" system;
    metricsDir = "/var/lib/kanto-metrics";
    optionalRepoUnits = [
      "alloy.service"
      "comin.service"
      "k3s.service"
      "lemond.service"
      "prometheus-node-exporter.service"
      "sshd.service"
      "tailscaled.service"
    ];

    baseNixosModules = [
      {
        nixpkgs.pkgs = lib.mkDefault sharedPackageSets.x86_64-linux;
        networking.hostName = lib.mkDefault "vermilion";
        system.stateVersion = lib.mkDefault "26.05";
        fileSystems."/" = lib.mkDefault {
          device = "/dev/null";
          fsType = "ext4";
        };
        boot.loader.grub.device = lib.mkDefault "nodev";
        users.users.aly.isNormalUser = lib.mkDefault true;
        users.allowNoPasswordLogin = lib.mkDefault true;
      }
    ];
    baseNixosServiceNames =
      builtins.attrNames
      (inputs.nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = baseNixosModules;
      }).config.systemd.services;

    extraNixosStubModules = name:
      lib.optional (name == "strata") {
        hardware.amd-npu.gpuTarget = lib.mkDefault "gfx1151";
      };

    featureNixosNames =
      map (entry: lib.removePrefix "nixosModules." entry.id)
      (builtins.filter (entry: lib.hasPrefix "nixosModules." entry.id) featureModules);

    checkNixosModuleIsolation = name: let
      prefix = "nixosModules.${name}";
      evaled = inputs.nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = baseNixosModules ++ [self.nixosModules.${name}] ++ extraNixosStubModules name;
      };
      cfg = evaled.config;

      failedAssertions = map (entry: "${prefix}: assertion failed: ${entry.message}") (builtins.filter (entry: !entry.assertion) cfg.assertions);

      upstreamServiceNames = lib.unique (lib.concatLists (map (
          def:
            if !(lib.hasPrefix selfPrefix (toString def.file)) && builtins.isAttrs def.value
            then builtins.attrNames def.value
            else []
        )
        evaled.options.systemd.services.definitionsWithLocations));

      addedServices = lib.filterAttrs (svcName: _: !(builtins.elem svcName baseNixosServiceNames)) cfg.systemd.services;
      isRunnableService = svc:
        (svc.script or "")
        != ""
        || (svc.serviceConfig.ExecStart or null) != null
        || (svc.startCommand or null) != null;
      stubServiceFailures = lib.concatLists (lib.mapAttrsToList (svcName: svc:
          lib.optional (!(builtins.elem svcName upstreamServiceNames) && !isRunnableService svc)
          "${prefix}: systemd.services.${svcName} has no ExecStart/script (unguarded override of disabled service?)")
        addedServices);

      unitExists = unit:
        if lib.hasSuffix ".service" unit
        then cfg.systemd.services ? ${lib.removeSuffix ".service" unit}
        else if lib.hasSuffix ".target" unit
        then cfg.systemd.targets ? ${lib.removeSuffix ".target" unit}
        else true;

      referencedUnits = lib.unique (
        lib.concatLists (lib.mapAttrsToList (_: svc:
            (svc.after or [])
            ++ (svc.before or [])
            ++ (svc.requires or [])
            ++ (svc.wants or [])
            ++ (svc.bindsTo or [])
            ++ (svc.partOf or []))
          addedServices)
        ++ lib.concatLists (lib.mapAttrsToList (_: fs:
            lib.concatMap (opt:
              if lib.hasPrefix "x-systemd.after=" opt
              then [(lib.removePrefix "x-systemd.after=" opt)]
              else if lib.hasPrefix "x-systemd.requires=" opt
              then [(lib.removePrefix "x-systemd.requires=" opt)]
              else [])
            (fs.options or []))
          cfg.fileSystems)
      );
      danglingUnitFailures =
        map (unit: "${prefix}: references systemd unit ${unit} which is not enabled in standalone evaluation")
        (builtins.filter (unit: builtins.elem unit optionalRepoUnits && !(unitExists unit)) referencedUnits);

      hasAuthorizedKeys =
        lib.any (user:
          (user.openssh.authorizedKeys.keyFiles or [])
          != []
          || (user.openssh.authorizedKeys.keys or []) != [])
        (builtins.attrValues cfg.users.users);
      hasFishUser =
        lib.any (user: (user.shell or null) != null && (user.shell.pname or "") == "fish")
        (builtins.attrValues cfg.users.users);

      alloyText =
        if cfg.environment.etc ? "alloy/config.alloy"
        then cfg.environment.etc."alloy/config.alloy".text or ""
        else "";
      execText = lib.concatStringsSep "\n" (lib.concatLists (lib.mapAttrsToList (_: svc: let
          execStart = svc.serviceConfig.ExecStart or null;
          execStrings =
            if builtins.isList execStart
            then execStart
            else if builtins.isString execStart
            then [execStart]
            else [];
        in
          execStrings ++ (svc.serviceConfig.ReadWritePaths or []) ++ lib.optional ((svc.script or "") != "") svc.script)
        addedServices));

      referencesMetricsDir =
        lib.hasInfix metricsDir alloyText
        || lib.hasInfix metricsDir execText;
      createsMetricsDir = lib.any (rule: lib.hasInfix metricsDir rule) cfg.systemd.tmpfiles.rules;
      referencesTailscaleDns =
        lib.hasInfix ".narwhal-snapper.ts.net" alloyText
        || lib.any (machine: lib.hasInfix ".narwhal-snapper.ts.net" (machine.hostName or "")) cfg.nix.buildMachines;

      silentEnablementFailures =
        lib.optional (cfg.nix.gc.options != "" && !cfg.nix.gc.automatic)
        "${prefix}: sets nix.gc.options without nix.gc.automatic = true"
        ++ lib.optional (cfg.programs.nix-ld.libraries != [] && !cfg.programs.nix-ld.enable)
        "${prefix}: sets programs.nix-ld.libraries without programs.nix-ld.enable = true"
        ++ lib.optional ((cfg.networking.networkmanager.ensureProfiles.profiles or {}) != {} && !cfg.networking.networkmanager.enable)
        "${prefix}: sets networking.networkmanager.ensureProfiles without networking.networkmanager.enable = true"
        ++ lib.optional (((cfg.services.prometheus.exporters.node.enabledCollectors or []) != [] || (cfg.services.prometheus.exporters.node.extraFlags or []) != []) && !cfg.services.prometheus.exporters.node.enable)
        "${prefix}: configures services.prometheus.exporters.node without enabling it"
        ++ lib.optional (hasAuthorizedKeys && !cfg.services.openssh.enable)
        "${prefix}: configures openssh.authorizedKeys without services.openssh.enable = true"
        ++ lib.optional (cfg.services.fail2ban.enable && (cfg.services.fail2ban.jails.sshd.settings.enabled or false) && !cfg.services.openssh.enable)
        "${prefix}: enables fail2ban sshd jail without services.openssh.enable = true"
        ++ lib.optional (hasFishUser && !cfg.programs.fish.enable)
        "${prefix}: assigns fish login shell without programs.fish.enable = true"
        ++ lib.optional (referencesMetricsDir && !createsMetricsDir)
        "${prefix}: references ${metricsDir} without creating it in systemd.tmpfiles.rules"
        ++ lib.optional (referencesMetricsDir && !cfg.services.alloy.enable)
        "${prefix}: references ${metricsDir} without services.alloy.enable = true"
        ++ lib.optional (lib.hasInfix ''prometheus.scrape "comin"'' alloyText && !(cfg.services.comin.enable or false))
        "${prefix}: Alloy scrapes comin without services.comin.enable = true"
        ++ lib.optional (referencesTailscaleDns && !cfg.services.tailscale.enable)
        "${prefix}: references *.narwhal-snapper.ts.net without services.tailscale.enable = true";
    in
      failedAssertions ++ stubServiceFailures ++ danglingUnitFailures ++ silentEnablementFailures;

    moduleIsolationFailures = lib.concatMap checkNixosModuleIsolation featureNixosNames;

    mkAssertionCheck = name: failures:
      pkgs.runCommand name {} (
        if failures == []
        then ''touch "$out"''
        else ''
          printf '%s\n' ${lib.escapeShellArgs failures} >&2
          exit 1
        ''
      );
  in {
    checks =
      {
        module-keys = mkAssertionCheck "module-keys" moduleKeyFailures;
      }
      // lib.optionalAttrs isLinux {
        host-dedup = mkAssertionCheck "host-dedup" hostDedupFailures;
        host-eval-hygiene = mkAssertionCheck "host-eval-hygiene" hostEvalHygieneFailures;
        substituter-hygiene = mkAssertionCheck "substituter-hygiene" substituterHygieneFailures;
        secret-refs = mkAssertionCheck "secret-refs" secretRefFailures;
        module-isolation = mkAssertionCheck "module-isolation" moduleIsolationFailures;
      };
  };
}
