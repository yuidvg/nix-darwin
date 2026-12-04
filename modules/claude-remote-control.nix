# Always-on `claude remote-control` servers, one per folder, so the iPhone
# Claude app's Code tab (環境を選択 → Remote Control) lists exactly these
# folders as "<hostname> <folder name>" and can start sessions in any of them.
#
# - Started through a login zsh so spawned sessions get the user's normal PATH
#   (git, nix, …); `claude` itself is the absolute Nix store path.
# - caffeinate -i keeps the Mac from idle-sleeping while a server runs.
# - KeepAlive restarts a server after crashes or after it exits on its own
#   (it quits after ~10 minutes without network). ThrottleInterval keeps a
#   restart loop from spinning.
# - Spawn mode is the default same-dir. Spawned sessions run with
#   bypassPermissions so phone-driven sessions never stop on a prompt.
# - Needs a claude.ai login (not an API key), and each folder must be trusted
#   once interactively (`cd <folder> && claude`). The home folder itself can
#   never be trusted persistently, so it cannot be one of these folders.
#
# Stop one: launchctl bootout gui/$(id -u)/org.nixos.claude-rc-<name>
{
  pkgs,
  lib,
  userConfig,
  ...
}:
let
  home = "/Users/${userConfig.username}";
  claude = "${pkgs.llm-agents.claude-code}/bin/claude";

  # agent name suffix → start folder
  folders = {
    remote_agent = "${home}/remote_agent";
    Developer = "${home}/Developer";
    nix-darwin = "/private/etc/nix-darwin";
  };

  mkAgent = name: dir: {
    name = "claude-rc-${name}";
    value.serviceConfig = {
      ProgramArguments = [
        "/bin/zsh"
        "-lc"
        "mkdir -p ${lib.escapeShellArg dir} && cd ${lib.escapeShellArg dir} && exec /usr/bin/caffeinate -i ${claude} remote-control --permission-mode bypassPermissions"
      ];
      RunAtLoad = true;
      KeepAlive = true;
      ThrottleInterval = 30;
      StandardOutPath = "/tmp/claude-rc-${name}.log";
      StandardErrorPath = "/tmp/claude-rc-${name}.err";
    };
  };
in
{
  launchd.user.agents = lib.mapAttrs' mkAgent folders;
}
