{
  description = "yui's nix-darwin configuration";

  inputs = {
    nixpkgs.url = "github:numtide/nixpkgs-unfree?ref=nixos-unstable";
    nix-darwin.url = "github:nix-darwin/nix-darwin/master";
    nix-darwin.inputs.nixpkgs.follows = "nixpkgs";

    home-manager.url = "github:nix-community/home-manager/master";
    home-manager.inputs.nixpkgs.follows = "nixpkgs";

    mac-app-util.url = "github:hraban/mac-app-util";
    # SBCL >= 2.6.6 fixes static-space allocation on macOS 27 / Apple Silicon.
    mac-app-util.inputs.nixpkgs.follows = "nixpkgs";

    sops-nix.url = "github:Mic92/sops-nix";
    sops-nix.inputs.nixpkgs.follows = "nixpkgs";

    # Kimi Code CLI agent
    kimi-cli.url = "github:MoonshotAI/kimi-cli";

    # AI coding agents: Claude Code, Codex, etc. (daily auto-updated overlay)
    llm-agents.url = "github:numtide/llm-agents.nix";

    # Haskell Dev Environment
    flake-parts.url = "github:hercules-ci/flake-parts";
    haskell-flake.url = "github:srid/haskell-flake";

    # Video mirror: launchd jobs + Postgres (services.mirror.*). Points at the
    # local git checkout, so: commit there → `nix flake update mirror` → ./apply
    mirror.url = "git+file:///Users/yui/Developer/diverge/deleted";
    mirror.inputs.nixpkgs.follows = "nixpkgs";

    wifi-monitor.url = "github:yuidvg/wifi_monitor/86faccd6cab699be754d42772e1289e566daa40e";
    wifi-monitor.inputs.nixpkgs.follows = "nixpkgs";

    # Personal agent skills. Pinned to a commit that ships the impeccable
    # engine (`nix/impeccable-engine.nix`), the purchase-research skill
    # that delegates searching and page reading to meguri, and the
    # functional-c skill. The skills flake keeps its own nixpkgs
    # (nixos-26.05) so x86_64-darwin still evaluates; do not follow this
    # flake's nixpkgs.
    skills.url = "github:yuidvg/skills/09da5be292256f668a5b3e66ddfebccd2df48f71";

    # Purchase-research CLI used by the purchase-research skill. Pinned to the
    # master head checked on 2026-12-05; CI pushes master builds to
    # meguri.cachix.org (substituter set below). Do not follow this flake's
    # nixpkgs: meguri is built and tested against its own flake.lock.
    meguri.url = "github:yuidvg/meguri/55fbfac4a96de1bc827743c7f861eeb03eaae534";

    # InVPN keeps its qualified Python/sing-box versions in the product flake.
    invpn.url = "github:yuidvg/in-vpn/v0.1.0";
  };

  outputs =
    inputs@{
      self,
      nixpkgs,
      nix-darwin,
      flake-parts,
      haskell-flake,
      ...
    }:
    let
      system = "aarch64-darwin";

      # Single tenant: this flake configures exactly one machine (yui's).
      # No mkSystem/mkDownstreamFlake indirection — the config is inlined below.
      userConfig = {
        username = "yui";
        hostname = "Yuis-MacBook-Pro";
        gitName = "Yui Nishimura";
        gitEmail = "nisshi.yui79@gmail.com";
      };
      secretsFile = ./secrets.yaml;
    in
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "aarch64-darwin"
        "x86_64-darwin"
      ];
      imports = [ inputs.haskell-flake.flakeModule ];

      perSystem =
        {
          self',
          pkgs,
          config,
          ...
        }:
        {
          # Haskell Configuration via haskell-flake
          haskellProjects.default = {
            # The scripts directory containing the .cabal file
            projectRoot = ./scripts;

            devShell = {
              enable = true;
              tools = hp: {
                haskell-language-server = hp.haskell-language-server;
                fourmolu = hp.fourmolu;
                cabal-gild = pkgs.haskellPackages.cabal-gild;
              };
              hlsCheck.enable = true;
              hoogle = false;
            };
          };

          # XcodeBuildMCP: hermetic MCP server (no npx)
          packages.xcodebuildmcp = import ./packages/xcodebuildmcp { inherit pkgs; };

          # CodeLayer: AI coding agent (macOS .app + CLI)
          packages.codelayer = import ./packages/codelayer { inherit pkgs; };

          packages.cosense-cli = import ./packages/cosense-cli { inherit pkgs; };

          # Shared skills → Claude Desktop uploadable ZIPs
          packages.desktop-skills = import ./packages/desktop-skills {
            inherit pkgs;
            skillsDir = "${inputs.skills}/skills";
            skillNames = import ./lib/enabled-skills.nix;
          };

          # Copy skill ZIPs to ~/Desktop (or custom dir)
          # Usage: nix run .#zip-skills [-- /path/to/output]
          packages.zip-skills = pkgs.writeShellApplication {
            name = "zip-skills";
            text = ''
              OUTDIR="''${1:-$HOME/Desktop}/claude-skills"
              mkdir -p "$OUTDIR"

              echo "Copying skill ZIPs to $OUTDIR ..."

              copied=()
              for zip in "${self'.packages.desktop-skills}"/*.zip; do
                name=$(basename "$zip")
                cp -f "$zip" "$OUTDIR/$name"
                copied+=("$name")
                echo "  $name"
              done

              echo ""
              echo "=== ''${#copied[@]} skill ZIPs exported to $OUTDIR ==="
            '';
          };

          apps.zip-skills = {
            type = "app";
            program = "${self'.packages.zip-skills}/bin/zip-skills";
          };

          # lib/desktop-skills.nix → the Claude Desktop account.
          # Usage: nix run .#sync-desktop-skills            (plan, offline)
          #        nix run .#sync-desktop-skills -- apply   (upload via Safari)
          packages.sync-desktop-skills = import ./packages/desktop-skill-sync {
            inherit pkgs;
            skillZips = import ./packages/desktop-skills {
              inherit pkgs;
              skillsDir = "${inputs.skills}/skills";
              skillNames = import ./lib/desktop-skills.nix;
            };
          };

          apps.sync-desktop-skills = {
            type = "app";
            program = "${self'.packages.sync-desktop-skills}/bin/sync-desktop-skills";
          };

          # Formatter for the flake itself. nixfmt-tree walks the whole tree
          # when `nix fmt` gets no arguments; bare nixfmt only reads stdin.
          formatter = pkgs.nixfmt-tree;
        };

      # Yuis-MacBook-Pro: full config including the video mirror and meguri.
      # macbook-nota: same config without the mirror, whose input is a local
      # checkout (~/Developer/diverge/deleted) that only exists on the main Mac,
      # and without meguri (the skill falls back to `nix run github:yuidvg/meguri`).
      flake.darwinConfigurations =
        let
          mkDarwin =
            {
              userConfig,
              withMirror,
              withMeguri,
              extraModules ? [ ],
            }:
            nix-darwin.lib.darwinSystem {
              specialArgs = {
                inherit userConfig;
              };

              modules = [
                inputs.invpn.darwinModules.default
                { programs.invpn.enable = true; }
                (
                  {
                    pkgs,
                    lib,
                    userConfig,
                    ...
                  }:
                  {
                    nix = {
                      settings = {
                        experimental-features = "nix-command flakes";
                        trusted-users = [
                          "root"
                          userConfig.username
                        ];
                        builders-use-substitutes = true;
                        accept-flake-config = true;
                        extra-substituters = [
                          "https://cache.numtide.com"
                          "https://devenv.cachix.org"
                        ]
                        # meguri's CI cache; an input flake's nixConfig is ignored.
                        ++ lib.optional withMeguri "https://meguri.cachix.org";
                        extra-trusted-public-keys = [
                          "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
                          "devenv.cachix.org-1:w1cLUi8dv3hnoSPGAuibQv+f9TZLr6cv/Hm9XgU50cw="
                        ]
                        ++ lib.optional withMeguri "meguri.cachix.org-1:POuG+8PtwL8jl33h8o645dGOBU1g17w7iGa9EL1nid0=";
                      };
                      linux-builder = {
                        enable = true;
                        ephemeral = true;
                        maxJobs = 4;
                        config = {
                          virtualisation = {
                            darwin-builder = {
                              diskSize = 40 * 1024;
                              memorySize = 8 * 1024;
                            };
                            cores = 6;
                          };
                        };
                      };
                    };

                    system.configurationRevision = self.rev or self.dirtyRev or null;
                    system.stateVersion = 6;
                    nixpkgs.hostPlatform = system;

                    nixpkgs.overlays = [
                      inputs.llm-agents.overlays.shared-nixpkgs
                      # onnxruntime 1.23.2 test code fails with -Werror on macOS (nodiscard warning in graph_test.cc)
                      (final: prev: {
                        pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
                          (pyFinal: pyPrev: {
                            onnxruntime = pyPrev.onnxruntime.overrideAttrs (_: {
                              doCheck = false;
                            });
                            # speechrecognition's test closure builds optional whisper backends;
                            # openai-whisper's audio test fails under the Darwin sandbox.
                            speechrecognition = pyPrev.speechrecognition.overridePythonAttrs (_: {
                              doCheck = false;
                            });
                            # pandas-stubs' typing tests fail against the current pandas/numpy
                            # (FutureWarning/DeprecationWarning behavior drifted); stubs still valid.
                            # Clear pythonImportsCheck too — it imports pandas, which is only a
                            # check input and drops out of scope once doCheck is off.
                            pandas-stubs = pyPrev.pandas-stubs.overridePythonAttrs (_: {
                              doCheck = false;
                              pythonImportsCheck = [ ];
                            });
                          })
                        ];
                      })
                    ];
                    nixpkgs.config.allowUnfreePredicate =
                      pkg:
                      builtins.elem (lib.getName pkg) [
                        "claude"
                        "claude-code"
                        "1password-cli"
                      ];

                    users.users.${userConfig.username} = {
                      name = userConfig.username;
                      home = "/Users/${userConfig.username}";
                      shell = pkgs.zsh;
                    };
                    system.primaryUser = userConfig.username;
                    system.defaults = {
                      CustomSystemPreferences."com.apple.security"."com.apple.security.authorization.ignoreArd" = true;
                    };
                    security.pam.services.sudo_local.touchIdAuth = true;

                    homebrew = {
                      enable = true;
                    };
                  }
                )

                ./modules/remote-access.nix
                ./modules/claude-remote-control.nix
                ./modules/karabiner.nix

                inputs.home-manager.darwinModules.home-manager
                {
                  home-manager.useGlobalPkgs = true;
                  home-manager.useUserPackages = true;
                  home-manager.backupFileExtension = "backup";
                  home-manager.extraSpecialArgs = {
                    inherit userConfig secretsFile;
                    skills = inputs.skills;
                  };
                  home-manager.users.${userConfig.username} =
                    {
                      config,
                      lib,
                      pkgs,
                      ...
                    }:
                    {
                      home.packages = [
                        inputs.kimi-cli.packages.${system}.default
                        (import ./packages/codelayer { inherit pkgs; })
                      ]
                      # `meguri` on PATH for the purchase-research skill.
                      ++ lib.optional withMeguri inputs.meguri.packages.${system}.default;

                      # Prefer the managed CLI over the earlier ~/.local/bin wrappers.
                      home.sessionPath = lib.mkBefore [
                        "${inputs.invpn.packages.${system}.invpn}/bin"
                      ];

                      imports = [
                        inputs.mac-app-util.homeManagerModules.default
                        ./modules/base.nix
                        ./modules/claude-code.nix
                        ./modules/shared-scripts.nix
                        ./modules/local-llama.nix
                        ./personal.nix
                      ]
                      ++ (nixpkgs.lib.optional (secretsFile != null) inputs.sops-nix.homeManagerModules.sops);

                      programs.home-manager.enable = true;
                      services.wifi-monitor = {
                        enable = true;
                        package = inputs.wifi-monitor.packages.${system}.default;
                      };
                      home.username = userConfig.username;
                      home.homeDirectory = "/Users/${userConfig.username}";
                      home.stateVersion = "24.05";

                      sops = lib.mkIf (secretsFile != null) {
                        age.keyFile = "${config.home.homeDirectory}/.config/sops/age/keys.txt";
                        defaultSopsFile = secretsFile;
                      };

                      launchd.agents.sops-nix.config.EnvironmentVariables.PATH = lib.mkIf (secretsFile != null) (
                        lib.mkForce "/usr/bin:/bin:/usr/sbin:/sbin"
                      );
                    };
                }

                # Claude Code reads this as policySettings, so /voice no longer needs
                # to mutate the Home Manager-managed ~/.claude/settings.json symlink.
                (
                  { pkgs, lib, ... }:
                  let
                    claudeManagedSettings = pkgs.writeText "claude-managed-settings.json" (
                      builtins.toJSON {
                        voiceEnabled = true;
                      }
                    );
                  in
                  {
                    system.activationScripts.postActivation.text = lib.mkAfter ''
                      ${pkgs.coreutils}/bin/install -d -m 755 "/Library/Application Support/ClaudeCode"
                      ${pkgs.coreutils}/bin/install -m 644 "${claudeManagedSettings}" "/Library/Application Support/ClaudeCode/managed-settings.json"
                    '';
                  }
                )
              ]
              ++ nixpkgs.lib.optionals withMirror [
                # Video mirror (the module owns everything: Postgres, bootstrap, jobs)
                inputs.mirror.darwinModules.default
                ./modules/mirror-vpn.nix
                {
                  services.mirror = {
                    enable = true;
                    vpn.enable = true;
                    dataDir = "/Users/${userConfig.username}/Developer/diverge/deleted/data";
                    # Web UI, always on; bound to this Mac's Tailscale IP so only the
                    # tailnet can reach it (no auth in the app itself).
                    serve = {
                      enable = true;
                      host = "100.93.204.33";
                      port = 8901;
                    };
                  };
                }
              ]
              ++ extraModules;
            };
        in
        {
          ${userConfig.hostname} = mkDarwin {
            inherit userConfig;
            withMirror = true;
            withMeguri = true;
          };
          macbook-nota = mkDarwin {
            userConfig = userConfig // {
              username = "yui.nishimura";
              hostname = "macbook-nota";
            };
            withMirror = false;
            withMeguri = false;
            extraModules = [
              # Keep-awake menu bar app. Amphetamine ships only on the Mac App
              # Store, and this Mac's Apple Account cannot get apps from it.
              { homebrew.casks = [ "keepingyouawake" ]; }
              # 1Password CLI. The 1Password app on this Mac ships no `op`
              # (only op-ssh-sign), and the app only talks to a CLI installed
              # at /usr/local/bin/op, which is where this module copies it.
              { programs._1password.enable = true; }
              # Trial on this Mac only: run the Linux builder on Apple's
              # Virtualization.framework, so x86_64-linux builds go through
              # Rosetta. Rosetta must be installed on the host:
              #   softwareupdate --install-rosetta --agree-to-license
              (
                { pkgs, ... }:
                {
                  nix.linux-builder = {
                    package = pkgs.darwin.linux-builder-vz;
                    systems = [
                      "aarch64-linux"
                      "x86_64-linux"
                    ];
                  };
                }
              )
            ];
          };
        };
    };
}
