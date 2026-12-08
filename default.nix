{
  config,
  lib,
  pkgs,
  ...
}: let
  inherit (lib) mkEnableOption mkIf mkOption mkPackageOption types;
  cfg = config.programs.claude-code;

  # R. The system rWrapper already carries languageserver, lintr and styler (216
  # entries in .libPaths()), so no private R environment is built here. These names
  # are deliberately distinct from R/Rscript: the --suffix below would lose to the
  # system wrapper, which sits far earlier on PATH.
  #
  # --vanilla is mandatory, not cosmetic: languageserver::run() speaks LSP on stdio,
  # and .Rprofile/.Renviron can print, which would corrupt the framing before the
  # initialize response. Rscript already implies --no-echo.
  rLanguageServer = pkgs.writeShellScriptBin "r-languageserver" ''
    exec Rscript --vanilla -e 'languageserver::run()' "$@"
  '';

  # Needs //bin/sh in sandbox.filesystem.allowRead: R's `utils` loads via system(),
  # which fails without it. The language server above runs in its own sandbox
  # (lsp-sandbox.sh), which provides /bin/sh.
  rLint = pkgs.writeShellScriptBin "r-lint" ''
    exec Rscript --vanilla -e 'print(lintr::lint(commandArgs(TRUE)[[1]]))' "$@"
  '';

  # PostToolUse formatter; see format-hook.sh. Built here rather than shipped
  # as a hooks/ file so there is nothing extra to keep in sync with
  # ~/.claude. Each formatter runs in the language-server sandbox, stdin to
  # stdout, and the hook writes the file itself.
  formatHook = pkgs.replaceVarsWith {
    src = ./module/format-hook.sh;
    name = "claude-format-hook";
    dir = "bin";
    isExecutable = true;
    replacements = {
      shell = pkgs.runtimeShell;
      jq = "${pkgs.jq}/bin/jq";
      runner = "${lspSandboxRunner}";
    };
  };

  # Rules that make Claude ask before running a command. Kept out of the managed
  # policy so the launcher can pass them per project, minus exact rules an
  # approved project file allows; see sandbox-guard.sh.
  askRules = ./module/ask-rules.json;

  # `claude-approve`: approves a project's own settings files, one whole file at
  # a time, by hash; see approve-settings.sh. Installed next to `claude`.
  approveSettings = pkgs.replaceVarsWith {
    src = ./module/approve-settings.sh;
    name = "claude-approve";
    dir = "bin";
    isExecutable = true;
    replacements = {
      shell = pkgs.runtimeShell;
      path = lib.makeBinPath [pkgs.jq pkgs.git pkgs.coreutils pkgs.gnugrep pkgs.gawk];
      ask = askRules;
    };
  };
  approve = "${approveSettings}/bin/claude-approve";

  # SessionStart hook: warns when project settings files were ignored because
  # of --setting-sources user; see settings-notice.sh.
  settingsNotice = pkgs.replaceVarsWith {
    src = ./module/settings-notice.sh;
    name = "claude-settings-notice";
    dir = "bin";
    isExecutable = true;
    replacements = {
      shell = pkgs.runtimeShell;
      path = lib.makeBinPath [pkgs.jq pkgs.git pkgs.coreutils pkgs.gnused pkgs.findutils];
      inherit approve;
    };
  };

  # Decides at launch whether the project's own settings may load; see
  # project-sources.sh.
  projectSources = pkgs.replaceVarsWith {
    src = ./module/project-sources.sh;
    name = "claude-project-sources";
    isExecutable = true;
    replacements = {
      shell = pkgs.runtimeShell;
      path = lib.makeBinPath [pkgs.jq pkgs.git pkgs.coreutils];
      force = lib.optionalString cfg.ignoreProjectSettings "1";
      inherit approve;
    };
  };

  # Project-specific sandbox rules, computed at launch; see sandbox-guard.sh.
  sandboxGuard = pkgs.replaceVarsWith {
    src = ./module/sandbox-guard.sh;
    name = "claude-sandbox-guard";
    isExecutable = true;
    replacements = {
      shell = pkgs.runtimeShell;
      path = lib.makeBinPath [pkgs.git pkgs.jq pkgs.coreutils];
      policy = lib.optionalString (cfg.managedSettings != null) "1";
      presets = pkgs.writeText "claude-network-presets.json" (builtins.toJSON cfg.networkPresets);
      ask = askRules;
      proxyport = lib.optionalString cfg.openNetwork.enable (toString cfg.openNetwork.port);
      inherit approve;
    };
  };

  # The local proxy for projects opened with "*"; see open-proxy.conf.
  openProxyConf = pkgs.replaceVars ./module/open-proxy.conf {
    port = toString cfg.openNetwork.port;
  };

  # Per-server bubblewrap sandbox for language servers; see lsp-sandbox.sh.
  lspSandboxRunner = pkgs.replaceVarsWith {
    src = ./module/lsp-sandbox.sh;
    name = "claude-lsp-sandbox";
    isExecutable = true;
    replacements = {
      shell = pkgs.runtimeShell;
      bwrap = "${pkgs.bubblewrap}/bin/bwrap";
      helperPath = lib.makeBinPath [pkgs.coreutils pkgs.gnugrep];
      networkServers = lib.concatStringsSep " " cfg.lspSandbox.network;
    };
  };

  # One wrapper per LSP command, named exactly like it, resolving the real binary
  # from `tools` at build time. Prefixed to PATH so it wins over every other copy
  # (a dev shell's or ~/.cargo/bin's) for the servers Claude spawns by bare name.
  sandboxedLsps = pkgs.runCommand "claude-lsp-sandboxed" {} ''
    mkdir -p $out/bin
    # Look servers up on the tools' PATH only; the builder's own PATH (mkdir,
    # chmod) stays untouched.
    tools=${lib.makeBinPath finalTools}
    for c in ${lib.escapeShellArgs cfg.lspCommands}; do
      real=$(PATH=$tools command -v "$c") || { echo "programs.claude-code: LSP command not on PATH: $c" >&2; exit 1; }
      printf '#!${pkgs.runtimeShell}\nexec ${lspSandboxRunner} %q %q "$@"\n' "$c" "$real" > "$out/bin/$c"
      chmod +x "$out/bin/$c"
    done
  '';

  # bubblewrap, ripgrep, procps and socat are deliberately absent: nixpkgs' own
  # claude-code already --prefixes them, which beats this module's --suffix.
  defaultToolSets = with pkgs; {
    core = [formatHook settingsNotice];
    c = [
      clang # no compiler is on PATH otherwise; clangd cannot resolve <stdio.h>
      clang-tools # clangd, clang-format, clang-tidy, clang-include-cleaner
      clang-analyzer # scan-build
      cppcheck
      include-what-you-use
      bear # compile_commands.json for non-CMake builds
    ];
    build = [cmake gnumake ninja pkg-config];
    cmake = [neocmakelsp gersemi];
    debug = [gdb lldb]; # viable: /proc is mounted and ptrace works in the sandbox
    rust = [rust-analyzer rustc cargo rustfmt clippy];
    python = [pyright ruff ty]; # mypy/debugpy/pytest come from the system python3 env
    r = [air-formatter rLanguageServer rLint];
    bash = [bash-language-server shellcheck shfmt];
    lua = [lua-language-server stylua selene];
    nix = [nixd alejandra statix deadnix];
    web = [
      vscode-langservers-extracted # html, css, json, eslint servers
      # 6.x dropped --tsserver-path (the old wrapper here failed with "unknown
      # option") and finds TypeScript on its own; verified on a bare .ts file.
      typescript-language-server
      typescript # tsc; 7.x is the native build and also has `tsc --lsp --stdio`
      nodejs # node, npx -> resolves the project's own eslint/tsc
      biome # lint + format for JS/TS/JSON with no node_modules
      prettier
    ];
    ruby = [ruby ruby-lsp rubocop]; # ruby brings bundle, rake, rdbg, rbs, erb
    yaml = [yaml-language-server yamllint yamlfmt];
    toml = [taplo];
    ci = [actionlint zizmor];
    container = [hadolint dockerfile-language-server]; # binary is docker-langserver
    repo = [typos gitleaks];
    utils = [
      poppler-utils # pdftoppm: Claude's Read tool needs it to show PDF pages
      ast-grep
      sqlite
      yq-go
      valgrind
    ];
  };

  finalTools = cfg.tools ++ cfg.extraTools;

  wrapped = pkgs.symlinkJoin {
    name = "claude-code-${cfg.package.version}";
    paths = [cfg.package approveSettings];
    nativeBuildInputs = [pkgs.makeWrapper];
    postBuild = ''
      # /run/current-system/sw/bin (where NixOS's PATH finds coreutils) can't be
      # made visible inside the Bash sandbox: granting //run/current-system leaves
      # it absent, and granting //run/current-system/sw makes bwrap fail with
      # "Can't mount on symlink destination". The profile symlink below resolves
      # to the same store path and is readable via //nix/var/nix/profiles. Added
      # before `tools` so the system's own binaries keep their usual precedence.
      #
      # Claude runs Bash commands in $SHELL, which on NixOS is
      # /run/current-system/sw/bin/zsh -- absent in the sandbox for the same
      # reason, so every command fails with `execvp ... No such file or
      # directory`. Point it at a store path instead, which //nix/store covers.
      wrapProgram $out/bin/claude \
        --set-default CLAUDE_CODE_SHELL ${cfg.shell} \
        ${lib.optionalString cfg.lspSandbox.enable "--prefix PATH : ${sandboxedLsps}/bin"} \
        --suffix PATH : /nix/var/nix/profiles/system/sw/bin \
        --suffix PATH : ${lib.makeBinPath finalTools} \
        --set-default RUST_SRC_PATH ${pkgs.rustPlatform.rustLibSrc} \
        --set TZDIR ${pkgs.tzdata}/share/zoneinfo \
        --run 'ca=$(${pkgs.coreutils}/bin/readlink -f /etc/ssl/certs/ca-certificates.crt || true); case "$ca" in /nix/store/*) ;; *) ca=${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt ;; esac; export SSL_CERT_FILE="$ca" NIX_SSL_CERT_FILE="$ca"' \
        --run 'tz=$(${pkgs.coreutils}/bin/readlink -f /etc/localtime || true); case "$tz" in */zoneinfo/*) export TZ="''${TZ:-''${tz##*/zoneinfo/}}" ;; esac' \
        --run 'c="/tmp/claude-$UID/cache"; (umask 077 && mkdir -p "$c") && chmod 700 "$c"' \
        --run '[ -O "/tmp/claude-$UID" ] && [ -O "$c" ] || { echo "claude: /tmp/claude-$UID is not owned by you; refusing to start" >&2; exit 1; }' \
        --run 'export XDG_CACHE_HOME="''${XDG_CACHE_HOME:-$c}"' \
        --run 'export GEM_SPEC_CACHE="$c/gem"' \
        --run 'p=$(pwd -P); p="/tmp/claude-$UID/''${p//[^a-zA-Z0-9]/-}"' \
        --run 'export CARGO_HOME="$p/cargo" GOMODCACHE="$p/go-mod" PIP_CACHE_DIR="$p/pip" UV_CACHE_DIR="$p/uv" npm_config_cache="$p/npm"' \
        --run '__claude_guard=$(${sandboxGuard})' \
        --run 'export CLAUDE_ALLOWED_DOMAINS="$(printf %s "$__claude_guard" | ${pkgs.jq}/bin/jq -r "if .sandbox.network.httpProxyPort then \"*\" else (.sandbox.network.allowedDomains // []) | join(\" \") end" 2>/dev/null)"' \
        --run 'export CLAUDE_ASK_SKIPPED="$(printf %s "$__claude_guard" | ${pkgs.jq}/bin/jq -r --slurpfile a ${askRules} "(\$a[0] - (.permissions.ask // \$a[0])) | join(\", \")" 2>/dev/null)"' \
        --run '__claude_src=$(${projectSources} "$@") || __claude_src="--setting-sources user"' \
        --run 'if [ -n "$__claude_src" ]; then export CLAUDE_IGNORE_PROJECT_SETTINGS=1; else unset CLAUDE_IGNORE_PROJECT_SETTINGS; fi' \
        --add-flags '$__claude_src' \
        --add-flags '--settings "$__claude_guard"'

      # Every `command` named by an enabled LSP plugin must resolve on the PATH we
      # just built. Catches the dockerfile-language-server/docker-langserver class of
      # mismatch at rebuild time instead of in /plugin -> Errors.
      (
        export PATH=${lib.makeBinPath finalTools}
        missing=
        for c in ${lib.escapeShellArgs cfg.lspCommands}; do
          command -v "$c" > /dev/null 2>&1 || missing="$missing $c"
        done
        if [ -n "$missing" ]; then
          echo "programs.claude-code: LSP commands not on PATH:$missing" >&2
          exit 1
        fi
      )
    '';
  };
in {
  options.programs.claude-code = {
    enable = mkEnableOption "Claude Code with language servers, formatters, linters, analyzers and debuggers on PATH";
    package = mkPackageOption pkgs "claude-code" {}; # unfree; allowed below via nixpkgs.config.allowUnfreePackages

    finalPackage = mkOption {
      type = types.package;
      readOnly = true;
      description = "Wrapped claude. Use for per-user installs.";
    };
    installSystemWide = mkOption {
      type = types.bool;
      default = true;
      description = "Add finalPackage to environment.systemPackages.";
    };

    toolSets = mkOption {
      type = types.attrsOf (types.listOf types.package);
      default = defaultToolSets;
      defaultText = lib.literalMD "one group per ecosystem; see `default.nix`";
      description = ''
        Language tooling grouped by ecosystem. Note that `listOf` merges by
        concatenation, so another module setting `toolSets.ruby = []` *adds* nothing
        rather than clearing the group -- use `disabledToolSets` to drop one, or
        `lib.mkForce` to replace it.
      '';
    };
    disabledToolSets = mkOption {
      type = types.listOf types.str;
      default = [];
      example = ["debug" "ruby"];
      description = "Groups from `toolSets` to leave off the PATH (closure control).";
    };

    tools = mkOption {
      type = types.listOf types.package;
      default = lib.flatten (lib.attrValues (removeAttrs cfg.toolSets cfg.disabledToolSets));
      defaultText = lib.literalMD "`toolSets` flattened, minus `disabledToolSets`";
      description = "Appended to Claude Code's PATH (dev-shell tools win).";
    };
    shell = mkOption {
      type = types.str;
      default = "${pkgs.zsh}/bin/zsh";
      defaultText = lib.literalExpression ''"''${pkgs.zsh}/bin/zsh"'';
      example = lib.literalExpression ''"''${pkgs.bashInteractive}/bin/bash"'';
      description = ''
        Shell Claude runs Bash commands in (exported as CLAUDE_CODE_SHELL unless
        already set). Must be a /nix/store path: /run/current-system is not
        visible inside the sandbox.
      '';
    };
    managedSettings = mkOption {
      type = types.nullOr types.attrs;
      default = lib.importJSON ./module/managed-settings.json;
      defaultText = lib.literalMD "`module/managed-settings.json`";
      description = ''
        Installed as /etc/claude-code/managed-settings.json: the security policy
        (sandbox, permission rules, hooks, and the allowManaged*Only switches).
        Managed settings outrank every other source, so a repository's
        .claude/settings.json can't loosen them, and root owns the file, so
        neither Claude nor its Bash can edit it. null installs nothing.
      '';
    };
    networkPresets = mkOption {
      type = types.attrsOf (types.listOf types.str);
      default = {
        rust = ["crates.io" "index.crates.io" "static.crates.io"];
        python = ["pypi.org" "files.pythonhosted.org"];
        npm = ["registry.npmjs.org" "registry.yarnpkg.com"];
        lua = ["luarocks.org"];
        ruby = ["rubygems.org" "index.rubygems.org"];
        go = ["proxy.golang.org" "sum.golang.org"];
        r = ["cloud.r-project.org"];
        github = [
          "github.com"
          "api.github.com"
          "codeload.github.com"
          "raw.githubusercontent.com"
          "objects.githubusercontent.com"
          "release-assets.githubusercontent.com"
        ];
        gitlab = ["gitlab.com"];
        codeberg = ["codeberg.org"];
        sourcehut = ["git.sr.ht"];
        bitbucket = ["bitbucket.org" "api.bitbucket.org"];
      };
      description = ''
        Named groups of network sites. A project's entry in
        ~/.claude/allowed-domains.json (or an approved project settings file)
        can say "@rust" instead of listing the hosts. Merges with the defaults;
        add your own names freely.
      '';
    };
    openNetwork = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Run a local proxy (squid, on 127.0.0.1) so a project with "*" among its
          sites can reach any public site. Bash's traffic in such a project goes
          through it instead of through Claude Code's allowlist, and WebFetch and
          WebSearch stop asking. The proxy refuses this machine and private
          addresses. Other projects are unaffected. When off, "*" is ignored.
        '';
      };
      port = mkOption {
        type = types.port;
        default = 3128;
        description = "Port the open-network proxy listens on, on 127.0.0.1.";
      };
    };
    ignoreProjectSettings = mkOption {
      type = types.bool;
      default = false;
      description = ''
        Always start Claude with `--setting-sources user`, ignoring every
        project's settings, skills, commands, agents and CLAUDE.md. By default
        that happens only for projects whose settings contain keys the managed
        policy can't neutralise (see project-sources.sh).
      '';
    };
    lspSandbox = {
      enable = mkOption {
        type = types.bool;
        default = true;
        description = ''
          Run every command in `lspCommands` inside its own bubblewrap sandbox
          (no network, project read-only, $HOME hidden). Claude Code spawns
          language servers outside its Bash sandbox, and several of them execute
          project code.
        '';
      };
      network = mkOption {
        type = types.listOf types.str;
        default = [];
        example = ["yaml-language-server"];
        description = ''
          LSP commands allowed network access. Empty on purpose: the JSON and YAML
          servers fetch whatever address a file names as its schema, so a file
          Claude is tricked into writing could send data out that way.
        '';
      };
    };
    extraTools = mkOption {
      type = types.listOf types.package;
      default = [];
      description = "More packages appended to PATH, after `tools`.";
    };

    lspCommands = mkOption {
      type = types.listOf types.str;
      default =
        (lib.mapAttrsToList (_: s: s.command)
          (lib.importJSON ./config/marketplace/plugins/lsp-servers/.claude-plugin/plugin.json).lspServers)
        ++ [
          "clangd" # clangd-lsp@claude-plugins-official
          "pyright-langserver" # pyright-lsp@claude-plugins-official
          "rust-analyzer" # rust-analyzer-lsp@claude-plugins-official
          "lua-language-server" # lua-lsp@claude-plugins-official
          "typescript-language-server" # typescript-lsp@claude-plugins-official
          "ruby-lsp" # ruby-lsp@claude-plugins-official
        ];
      defaultText = lib.literalMD "every `command` in `config/marketplace/.../plugin.json`, plus the official plugins' binaries";
      description = "Binaries the build asserts are present on the wrapped PATH.";
    };
  };

  config = mkIf cfg.enable {
    # Allow exactly this one unfree package. The list merges additively with other
    # modules' allowUnfreePackages and composes with a user allowUnfreePredicate.
    # Literal name on purpose: reading cfg.package here needs pkgs, which is built
    # from nixpkgs.config (infinite recursion).
    nixpkgs.config.allowUnfreePackages = ["claude-code"];

    programs.claude-code.finalPackage = wrapped;
    environment.systemPackages = lib.optional cfg.installSystemWide cfg.finalPackage;

    # The policy file. "$schema" is only for editors; Claude Code ignores it.
    environment.etc."claude-code/managed-settings.json" = mkIf (cfg.managedSettings != null) {
      text = builtins.toJSON (removeAttrs cfg.managedSettings ["$schema"]);
      mode = "0644";
    };

    systemd.services.claude-code-proxy = mkIf cfg.openNetwork.enable {
      description = "Open-network proxy for Claude Code projects marked \"*\"";
      wantedBy = ["multi-user.target"];
      after = ["network.target" "nss-lookup.target"];
      serviceConfig = {
        ExecStart = "${pkgs.squid}/bin/squid -N -f ${openProxyConf}";
        Restart = "on-failure";
        DynamicUser = true;
        LogsDirectory = "claude-code-proxy";
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        PrivateDevices = true;
        NoNewPrivileges = true;
        RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX"];
      };
    };
  };
}
