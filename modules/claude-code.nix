# Managed dotfiles: Claude Code, Codex, Gemini, Antigravity, Cursor
# Includes Xcode 26.3 Claude Agent MCP bridge for Reliable OMI / iOS BLE dev
{
  config,
  pkgs,
  lib,
  skills,
  userConfig,
  ...
}:
let
  expandTemplatesDir = import ../lib/expand-templates-dir.nix { inherit pkgs lib; };
  enabledSkills = import ../lib/enabled-skills.nix;
  skillSystem = pkgs.stdenv.hostPlatform.system;
  # Source tree of github:yuidvg/skills. Packaged links come from the Home
  # Manager module; this path is for host adapters that read SKILL.md.
  skillRoot = "${skills}/skills";

  xcodebuildmcp = import ../packages/xcodebuildmcp { inherit pkgs; };
  # Claude Desktop chat has no shell; this MCP passes argv straight to local
  # CLIs (cosense, gws, freee-call, ...). Claude Code and Codex run them directly.
  cliMcpServerCommand = import ../packages/cli-mcp {
    inherit pkgs;
    path = [
      "/etc/profiles/per-user/${config.home.username}/bin"
      "${config.home.homeDirectory}/.nix-profile/bin"
      "/run/current-system/sw/bin"
      "/nix/var/nix/profiles/default/bin"
      "/usr/local/bin"
      "/opt/homebrew/bin"
      "/usr/bin"
      "/bin"
      "/usr/sbin"
      "/sbin"
    ];
  };

  # Claude Desktop uploadable skill ZIPs
  desktopSkills = import ../packages/desktop-skills {
    inherit pkgs;
    skillsDir = skillRoot;
    skillNames = enabledSkills;
  };

  # XcodeBuildMCP: shared between CLI and Xcode Agent
  xcodeBuildMcpEnv = {
    INCREMENTAL_BUILDS_ENABLED = "true";
    XCODEBUILDMCP_DYNAMIC_TOOLS = "true";
  };

  # MCP server config fragment — single source of truth for both CLI and Xcode Agent.
  # Uses absolute Nix store path: no npx, no npm cache, fully hermetic.
  xcodeBuildMcpServer = {
    command = "${xcodebuildmcp}/bin/xcodebuildmcp";
    args = [ "mcp" ];
    env = xcodeBuildMcpEnv;
  };

  # freee MCP (会計・人事労務・請求書・工数管理・販売)
  # Why npx: upstream は bun-only (bun.lock のみ)。
  # buildNpmPackage 不可、bun2nix は将来の課題。
  # 版は Nix 文字列で固定 → version drift は封じ込め済み。
  freeeMcpVersion = "0.26.7";
  freeeMcpServer = {
    command = "${pkgs.nodejs_22}/bin/npx";
    args = [
      "-y"
      "-p"
      "freee-mcp@${freeeMcpVersion}"
      "freee-mcp"
    ];
  };

  cliMcpServer = {
    command = cliMcpServerCommand;
    args = [ ];
    env = { };
  };

  # apple-mcp is invoked through bunx and resolves "latest" at runtime.
  appleMcpServer = {
    command = "${pkgs.bun}/bin/bunx";
    args = [
      "--no-cache"
      "apple-mcp@latest"
    ];
  };

  timescrollMcpServer = {
    command = "/Applications/TimeScroll.app/Contents/Helpers/timescroll-mcp.app/Contents/MacOS/timescroll-mcp";
  };

  # Codex-local Beeper MCP on the LAN. No credentials live in this definition.
  beeperMcpServer = {
    url = "http://192.168.10.5:23373/v0/mcp";
  };

  # Notion's hosted MCP (streamable HTTP). Sign-in is OAuth, done once per
  # client; the token lives in that client's own store, not here.
  notionMcpServer = {
    url = "https://mcp.notion.com/mcp";
  };

  # Slack's hosted MCP. It has no dynamic client registration, so the entry
  # carries the public client ID and callback port that Slack publishes in
  # slackapi/slack-mcp-plugin (.mcp.json), the plugin `claude plugin install
  # slack` installs. There is no client secret; the token from the one-time
  # OAuth sign-in lives in Claude Code's own store.
  slackMcpServer = {
    url = "https://mcp.slack.com/mcp";
    oauth = {
      clientId = "1601185624273.8899143856786";
      callbackPort = 3118;
    };
  };

  # One spec, projected only onto the clients that already had that server.
  # Codex node_repl is intentionally absent: ChatGPT.app rewrites it.
  # Omitting a name stops managing it and leaves the live entry in place.
  # Putting the name in a target's remove list deletes it.
  mcpServerSpecs = {
    XcodeBuildMCP = xcodeBuildMcpServer;
    freee = freeeMcpServer;
    cli = cliMcpServer;
    apple-mcp = appleMcpServer;
    timescroll = timescrollMcpServer;
    beeper = beeperMcpServer;
    notion = notionMcpServer;
    slack = slackMcpServer;
  };

  mcpTargets = {
    "claude-code" = [
      "XcodeBuildMCP"
      "freee"
      "notion"
      "slack"
    ];
    "claude-code-project" = [ "timescroll" ];
    "claude-desktop" = [
      "apple-mcp"
      "cli"
    ];
    codex = [
      "XcodeBuildMCP"
      "freee"
      "apple-mcp"
      "timescroll"
      "beeper"
    ];
    "xcode-agent" = [ "XcodeBuildMCP" ];
    # Antigravity gets what Claude Code has, except slack. Its server entry
    # has no key for a pre-registered OAuth client, and Slack's hosted MCP
    # offers no dynamic client registration, so the sign-in cannot start.
    antigravity = [
      "XcodeBuildMCP"
      "freee"
      "notion"
    ];
  };

  mcpRemove = {
    "claude-code" = [ "cosense" ];
    "claude-code-project" = [ ];
    "claude-desktop" = [ ];
    codex = [ "cosense" ];
    "xcode-agent" = [ ];
    antigravity = [ ];
  };

  # Claude Code reads a URL server from ~/.claude.json only when the entry
  # names its transport. Codex takes the bare url. `oauth` (a pre-registered
  # client) is a Claude Code key, so it goes to the same targets only.
  mcpNeedsTransport = target: lib.hasPrefix "claude-code" target;

  normalizeMcp =
    target: spec:
    if spec ? url then
      {
        inherit (spec) url;
      }
      // lib.optionalAttrs (mcpNeedsTransport target) (
        { type = "http"; } // lib.optionalAttrs (spec ? oauth) { inherit (spec) oauth; }
      )
    else
      {
        command = spec.command;
        args = spec.args or [ ];
        env = spec.env or { };
      };

  serversFor =
    target:
    lib.listToAttrs (
      map (name: {
        inherit name;
        value = normalizeMcp target mcpServerSpecs.${name};
      }) mcpTargets.${target}
    );

  mcpProjectionPlan = pkgs.writeText "mcp-projection.json" (
    builtins.toJSON {
      json = [
        {
          path = ".claude.json";
          pointer = [ "mcpServers" ];
          servers = serversFor "claude-code";
          remove = mcpRemove."claude-code";
        }
        {
          path = ".claude.json";
          pointer = [
            "projects"
            config.home.homeDirectory
            "mcpServers"
          ];
          servers = serversFor "claude-code-project";
          remove = mcpRemove."claude-code-project";
        }
        {
          path = "Library/Application Support/Claude/claude_desktop_config.json";
          pointer = [ "mcpServers" ];
          servers = serversFor "claude-desktop";
          remove = mcpRemove."claude-desktop";
        }
        {
          # Antigravity's global MCP file. A URL server is the bare url.
          path = ".gemini/config/mcp_config.json";
          pointer = [ "mcpServers" ];
          servers = serversFor "antigravity";
          remove = mcpRemove.antigravity;
        }
      ];
      toml = [
        {
          path = ".codex/config.toml";
          table = [ "mcp_servers" ];
          servers = serversFor "codex";
          remove = mcpRemove.codex;
        }
      ];
    }
  );

  sharedAgentEnvNames = [
    "GOOGLE_WORKSPACE_CLI_KEYRING_BACKEND"
    "SOPS_AGE_KEY_FILE"
  ];

  inheritedAgentEnv = builtins.listToAttrs (
    map (name: {
      inherit name;
      value = builtins.getAttr name config.home.sessionVariables;
    }) (builtins.filter (name: builtins.hasAttr name config.home.sessionVariables) sharedAgentEnvNames)
  );

  # One semantic environment, projected into each agent's native config format.
  sharedAgentEnv = {
    CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS = "1";
  }
  // inheritedAgentEnv;

  codexConfigPython = pkgs.python313.withPackages (ps: [ ps.tomlkit ]);

  codexConfigMergeScript = pkgs.writeText "merge-codex-config.py" ''
    from collections.abc import MutableMapping
    from datetime import datetime, timezone
    from pathlib import Path
    import json
    import sys

    import tomlkit

    managed_path = Path(sys.argv[1])
    config_path = Path(sys.argv[2])

    def merge(target, source):
        for key, value in source.items():
            if isinstance(value, dict):
                current = target.get(key)
                target[key] = merge(
                    current if isinstance(current, MutableMapping) else tomlkit.table(),
                    value,
                )
            else:
                target[key] = value
        return target

    managed = json.loads(managed_path.read_text())

    try:
        document = tomlkit.parse(config_path.read_text()) if config_path.exists() else tomlkit.document()
    except Exception as exc:
        backup_path = config_path.with_suffix(
            f".toml.invalid-{datetime.now(timezone.utc).strftime('%Y%m%d%H%M%S')}"
        )
        config_path.rename(backup_path)
        print(f"warning: moved invalid Codex config to {backup_path}: {exc}", file=sys.stderr)
        document = tomlkit.document()

    config_path.write_text(tomlkit.dumps(merge(document, managed)))
  '';

  # Xcode Agent runs in a sandboxed environment without PATH inheritance.
  # All commands must use absolute Nix store paths.
  xcodeAgentConfigDir = "Library/Developer/Xcode/CodingAssistant/ClaudeAgentConfig";

  # Host adapters layered on the skills flake. The flake links the packaged
  # folder. Impeccable's engine comes from the skills flake
  # (`nix/impeccable-engine.nix`); this module does not bind IMPECCABLE_BIN,
  # so that skill keeps the module's own links.
  #
  # `@[...]` includes resolve against prompt/*.md. No skill SKILL.md uses
  # them today, so that path does not replace the packaged link unless an
  # include appears.
  skillHasPromptInclude =
    name:
    let
      skillMd = skillRoot + "/${name}/SKILL.md";
    in
    builtins.pathExists skillMd && lib.hasInfix "@[" (builtins.readFile skillMd);

  expandSkill =
    name:
    expandTemplatesDir {
      templateScope = ../prompt;
      src = skillRoot + "/${name}";
    };

  # Codex and Pi require SKILL.md with frontmatter. Used only after a host
  # rewrite; the skills module already does this for packaged folders.
  portableSkill =
    name: src:
    pkgs.runCommand "portable-skill-${name}" { } ''
      mkdir -p "$out"
      cp -R ${src}/. "$out/"

      if [ ! -f "$out/SKILL.md" ] && [ -f "$out/index.md" ]; then
        cp "$out/index.md" "$out/SKILL.md"
      fi

      if [ -f "$out/SKILL.md" ]; then
        first_line="$(${pkgs.coreutils}/bin/head -n 1 "$out/SKILL.md" || true)"
        if [ "$first_line" != "---" ]; then
          tmp="$out/SKILL.md.with-frontmatter"
          {
            echo "---"
            echo "name: ${name}"
            echo "description: Shared ${name} skill from the Claude Code skillpack."
            echo "---"
            echo
            cat "$out/SKILL.md"
          } > "$tmp"
          mv "$tmp" "$out/SKILL.md"
        fi
      fi
    '';

  hostSkill =
    name:
    let
      packaged = skills.packages.${skillSystem}.${name};
    in
    if skillHasPromptInclude name then expandSkill name else packaged;

  hostAdaptedSkills = builtins.filter skillHasPromptInclude enabledSkills;

  hostSkillLinks = builtins.listToAttrs (
    lib.concatMap (
      name:
      let
        claude = hostSkill name;
        portable = portableSkill name claude;
      in
      [
        {
          name = ".claude/skills/${name}";
          value.source = lib.mkForce claude;
        }
        {
          name = ".codex/skills/${name}";
          value.source = lib.mkForce portable;
        }
        {
          name = ".pi/agent/skills/${name}";
          value.source = lib.mkForce portable;
        }
      ]
    ) hostAdaptedSkills
  );

  # Antigravity discovers global skills in ~/.gemini/config/skills/<name>.
  # It drops a SKILL.md without frontmatter, so it gets the portable
  # projection. The links are per file inside real directories
  # (`recursive`): its scan is not documented to follow a symlinked folder.
  antigravitySkillLinks = builtins.listToAttrs (
    map (name: {
      name = ".gemini/config/skills/${name}";
      value = {
        source = portableSkill name (hostSkill name);
        recursive = true;
      };
    }) enabledSkills
  );

  # LLM system-prompt wiring is intentionally DETACHED. The shared prompt
  # bodies (engineering, unix-principal, …) and the wrapper templates still
  # live under prompt/ as definitions, but are no longer projected into any
  # agent's always-on instruction file — each brain is emitted empty.
  # `instructionTemplate` stays in agentProfiles as the dormant re-attach point;
  # restoring the old `expandTemplate` projection here re-wires it. Skills
  # come from the skills flake; MCP and settings are unaffected.
  #
  # The exception is the instructions of a profile with `hostScoped = true`.
  # Its instruction file is prompt/every-host.md, which applies on every
  # machine, followed by prompt/hosts/<hostname>.md, which holds what applies
  # on one machine only (e.g. the work Mac). The host file is optional.
  everyHostInstruction = ../prompt/every-host.md;
  hostInstruction = ../prompt/hosts + "/${userConfig.hostname}.md";
  hostScopedInstructions = lib.concatMapStringsSep "\n" builtins.readFile (
    [ everyHostInstruction ] ++ lib.optional (builtins.pathExists hostInstruction) hostInstruction
  );

  mkAgentAttrs =
    {
      instructionPath,
      hostScoped ? false,
      ...
    }:
    {
      "${instructionPath}".text = if hostScoped then hostScopedInstructions else "";
    };

  agentProfiles = [
    {
      instructionPath = ".claude/CLAUDE.md";
      instructionTemplate = ../prompt/claude-code/claude.md;
      hostScoped = true;
    }
    {
      # Read by Antigravity and Gemini CLI as the global rules file.
      instructionPath = ".gemini/GEMINI.md";
      hostScoped = true;
    }
    {
      instructionPath = ".codex/AGENTS.md";
      instructionTemplate = ../prompt/codex/agent.md;
    }
  ];

  agentFiles = builtins.foldl' (acc: profile: acc // (mkAgentAttrs profile)) { } agentProfiles;

  codexManagedConfig = {
    approval_policy = "never";
    sandbox_mode = "danger-full-access";
    suppress_unstable_features_warning = true;

    # `model` is intentionally unmanaged — it changes often and is set ad hoc
    # (codex /model, manual edits). The tomlkit merge in `codexDefaults` is
    # non-destructive, so the on-disk model value survives rebuilds.
    model_reasoning_effort = "xhigh";
    service_tier = "fast";
    model_provider = "openai";
    preferred_auth_method = "chatgpt";
    personality = "pragmatic";

    features = {
      multi_agent = true;
    };

    shell_environment_policy = {
      "inherit" = "core";
      set = sharedAgentEnv;
    };

    profiles = {
      safe = {
        approval_policy = "on-request";
        sandbox_mode = "workspace-write";
        model_reasoning_effort = "medium";
      };
      fast-local = {
        approval_policy = "never";
        sandbox_mode = "danger-full-access";
        model_reasoning_effort = "low";
      };
    };

    plugins = {
      "computer-use@openai-bundled" = {
        enabled = false;
      };
      "browser@openai-bundled" = {
        enabled = false;
      };
      "chrome@openai-bundled" = {
        enabled = true;
      };
    };
  };

  codexManagedConfigFile = pkgs.writeText "codex-managed-config.json" (
    builtins.toJSON codexManagedConfig
  );

  # Claude Code user settings — structural keys only.
  # Volatile/interactive preferences (`model`, effort/`ultracode`) are
  # intentionally NOT declared here, so `/model` and `/effort` persist and
  # survive rebuilds. Same contract as the Codex `model` key above. These keys
  # are projected via a non-destructive jq merge (`claudeSettings` activation)
  # rather than a read-only `home.file` symlink, so Claude's own writes to
  # settings.json are preserved instead of being clobbered (or blocked).
  claudeSettingsManaged = {
    env = sharedAgentEnv;
    enableAutoMode = true;
    skipDangerousModePermissionPrompt = true;
    teammateMode = "tmux";
    # Native response-language setting: Claude Code injects "Always respond in
    # <language>" into its system prompt (also sets voice-dictation language).
    language = "japanese";
    statusLine = {
      type = "command";
      command = "bash ${config.home.homeDirectory}/.claude/statusline-command.sh";
    };
    permissions = {
      allow = [
        "Bash(grep:*)"
        "Bash(find:*)"
        "Bash(cat:*)"
        "Bash(ls:*)"
        "Bash(head:*)"
        "Bash(tail:*)"
        "Bash(wc:*)"
        "Bash(sed:*)"
        "Bash(rg:*)"
        "Bash(fd:*)"
        "Bash(tree:*)"
        "Bash(echo:*)"
        "Bash(printf:*)"
        "Bash(jq:*)"
        "Bash(freee-call:*)"
        "Bash(git log*)"
        "Bash(git diff*)"
        "Bash(git status*)"
        "Bash(git show*)"
        "Read"
        "Write"
        "WebSearch"
        "WebFetch"
      ];
    };
  };
  claudeSettingsManagedFile = pkgs.writeText "claude-settings-managed.json" (
    builtins.toJSON claudeSettingsManaged
  );
in
{
  imports = [ skills.homeManagerModules.default ];

  # Every skill that was installed from prompt/skills. The list is explicit
  # (lib/enabled-skills.nix); unknown names are rejected by the skills module.
  skills.enable = enabledSkills;

  home.packages = [
    pkgs.llm-agents.claude-code # Claude Code CLI
  ];

  home.file = {
    # ~/.claude/settings.json is intentionally NOT declared here. It is a
    # writable file that Claude mutates at runtime (/model, /effort, ...), so it
    # cannot be a read-only symlink. Structural keys are merged in by the
    # `claudeSettings` activation below (see `claudeSettingsManaged`).

    # Status line: the script referenced by statusLine.command above. Co-located
    # with settings.json so the command and the script it runs are one source of
    # truth (was previously a hand-written, Nix-unmanaged file under ~/.claude).
    ".claude/statusline-command.sh" = {
      source = ../scripts/statusline-command.sh;
      executable = true;
    };

    # MCP client files stay writable. Activation upserts the owned names.
    # See mcpProjection below. A symlink would freeze the UI.

    # Xcode Agent MCP config (absolute Nix store paths required).
    # This file is the whole MCP document, so it is a managed symlink.
    # Xcode Agent ignores ~/.claude.json and ~/.claude/settings.json.
    "${xcodeAgentConfigDir}/.claude".text = builtins.toJSON {
      mcpServers = serversFor "xcode-agent";
    };

    # Claude Desktop: skill ZIPs for upload (⌘⇧G → ~/.claude/desktop-skills)
    ".claude/desktop-skills".source = desktopSkills;

    # Cursor brain detached — empty (see mkAgentAttrs note). prompt/cursor.md preserved.
    ".cursorrules".text = "";
  }
  // agentFiles
  // hostSkillLinks
  // antigravitySkillLinks;

  # Claude Code user settings: non-destructive deep merge into the writable
  # ~/.claude/settings.json. Structural keys (claudeSettingsManaged) are
  # re-asserted on every rebuild; volatile keys Claude itself writes (model,
  # effort/ultracode, ...) are preserved. Mirrors codexDefaults. Replaces the
  # old read-only symlink, which blocked /model and /effort from persisting.
  home.activation.claudeSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    SETTINGS="$HOME/.claude/settings.json"
    mkdir -p "$HOME/.claude"
    # Migration: a prior generation symlinked this to the read-only Nix store.
    # Drop that symlink so the merge below produces a writable real file.
    [ -L "$SETTINGS" ] && rm -f "$SETTINGS"
    if [ -f "$SETTINGS" ]; then
      # `.[0] * .[1]`: deep-merge, managed (RHS) wins at conflicting leaves;
      # any key only on disk (model, effort, ...) survives untouched.
      ${pkgs.jq}/bin/jq -s '.[0] * .[1]' "$SETTINGS" ${claudeSettingsManagedFile} \
        > "$SETTINGS.tmp" && mv "$SETTINGS.tmp" "$SETTINGS"
    else
      ${pkgs.jq}/bin/jq '.' ${claudeSettingsManagedFile} > "$SETTINGS"
    fi
  '';

  home.activation.codexDefaults = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    CODEX_CONFIG="$HOME/.codex/config.toml"
    mkdir -p "$HOME/.codex"
    ${codexConfigPython}/bin/python ${codexConfigMergeScript} ${codexManagedConfigFile} "$CODEX_CONFIG"
  '';

  # Upsert owned MCP servers into the writable client files. Runs after
  # codexDefaults so the generic TOML merge does not own mcp_servers.
  home.activation.mcpProjection = lib.hm.dag.entryAfter [ "writeBoundary" "codexDefaults" ] ''
    ${codexConfigPython}/bin/python ${../scripts/reconcile-mcp.py} \
      --home "$HOME" \
      ${mcpProjectionPlan}
  '';

  home.activation.xcodeAgentSymlinks = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    XCODE_DIR="$HOME/${xcodeAgentConfigDir}"
    mkdir -p "$XCODE_DIR"

    # Remove the link created by the retired shared commands projection.
    # Preserve user-created directories and links to other locations.
    if [ -L "$XCODE_DIR/commands" ] && \
       [ "$(${pkgs.coreutils}/bin/readlink "$XCODE_DIR/commands")" = "$HOME/.claude/commands" ]; then
      rm "$XCODE_DIR/commands"
    fi

    # skills: Xcode Agent dir → ~/.claude/skills (source of truth, Nix-managed)
    if [ ! -L "$XCODE_DIR/skills" ] && [ ! -e "$XCODE_DIR/skills" ]; then
      ln -s "$HOME/.claude/skills" "$XCODE_DIR/skills"
    fi
  '';

  # Xcode's own MCP bridge (for CLI → Xcode build/test/preview access):
  # claude mcp add --transport stdio xcode -- xcrun mcpbridge
}
