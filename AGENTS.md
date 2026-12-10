# Repository Instructions

This repository is the shared Nix/Home Manager source for local agent tooling.

## Source Of Truth

- Shared Claude Code, Codex, and Antigravity files are generated from `modules/claude-code.nix`.
- Agent prompts live under `prompt/`.
- Personal agent skills come from `github:yuidvg/skills`. `modules/claude-code.nix` imports that flake's Home Manager module and sets `skills.enable` from `lib/enabled-skills.nix`.
- The impeccable engine comes from `github:yuidvg/skills` `nix/impeccable-engine.nix`. This repo does not bind `IMPECCABLE_BIN`. Desktop skill ZIPs (`packages/desktop-skills`) still package the upstream portable launcher from `${inputs.skills}/skills`.
- Shared CLI tools live under `scripts/` and are wired through `modules/shared-scripts.nix`.
- Personal machine bindings belong in the downstream flake, not in this repository.

## Development Rules

- Before changing Nix/Home Manager, shared agent prompts, skills, or scripts, read `docs/nix-agent-tooling-runbook.md` and use its narrow validation path.
- Use `nix fmt` before finishing Nix changes.
- After a change, run `./apply` to switch, then commit and push to `main`, without asking first. Report any step that fails.
- Keep tool installation declarative through Nix/Home Manager.
- Treat `~/.claude/*`, `~/.codex/*`, and `~/.gemini/config/skills/*` generated files as outputs, not sources.
- Preserve mutable runtime state such as Codex project trust, plugin marketplace timestamps, and auth caches unless the task explicitly targets them.
- Do not embed new secret values in Nix, prompts, or generated dotfiles.
