# Always-on `claude remote-control` server, so the iPhone Claude app's Code tab
# can start new sessions on this Mac at any time (device card → pick a folder).
#
# - Started through a login zsh so spawned sessions get the user's normal PATH
#   (git, nix, …); `claude` itself is the absolute Nix store path.
# - caffeinate -i keeps the Mac from idle-sleeping while the server runs.
# - KeepAlive restarts it after crashes or after it exits on its own (the
#   server quits after ~10 minutes without network). ThrottleInterval keeps a
#   restart loop from spinning.
# - Spawn mode is the default same-dir: the start folder is not a git
#   repository, and --spawn worktree requires one.
# - Needs a claude.ai login (not an API key) and a one-time interactive run in
#   the start folder to answer the trust and "Enable Remote Control?" prompts.
#
# Stop: launchctl bootout gui/$(id -u)/org.nixos.claude-rc
{ pkgs, lib, ... }:
let
  startDir = "/";
  claude = "${pkgs.llm-agents.claude-code}/bin/claude";
in
{
  launchd.user.agents.claude-rc.serviceConfig = {
    ProgramArguments = [
      "/bin/zsh"
      "-lc"
      "cd ${lib.escapeShellArg startDir} && exec /usr/bin/caffeinate -i ${claude} remote-control"
    ];
    RunAtLoad = true;
    KeepAlive = true;
    ThrottleInterval = 30;
    StandardOutPath = "/tmp/claude-rc.log";
    StandardErrorPath = "/tmp/claude-rc.err";
  };
}
