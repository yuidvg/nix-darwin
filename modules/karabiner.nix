# Karabiner-Elements: install via Homebrew cask and keep our complex
# modification rules in ~/.config/karabiner/karabiner.json.
#
# nix-darwin's services.karabiner-elements still has the v14 daemon layout
# and does not work with Karabiner 15, so the cask installs the app.
#
# karabiner.json stays a writable file: Karabiner rewrites it whenever its
# settings UI changes. Each rebuild drops the rules we own (matched by
# description) from every profile and appends the current ones, so rules and
# settings added in the UI survive.
{
  config,
  pkgs,
  ...
}:
let
  claudeDesktop = [ "^com\\.anthropic\\.claudefordesktop$" ];

  # Claude Desktop: Enter inserts a newline, Cmd+Enter sends. This also stops
  # the Enter that commits a Japanese IME conversion from sending the message.
  # Based on https://gist.github.com/azu/10268f35f5c7c286e72398d2e3262796
  rules = [
    {
      description = "Claude Desktop: Enter → Shift+Enter (改行), Cmd+Enter → Enter (送信)";
      manipulators = [
        {
          type = "basic";
          from = {
            key_code = "return_or_enter";
            modifiers.mandatory = [ "command" ];
          };
          to = [ { key_code = "return_or_enter"; } ];
          conditions = [
            {
              type = "frontmost_application_if";
              bundle_identifiers = claudeDesktop;
            }
          ];
        }
        {
          type = "basic";
          from.key_code = "return_or_enter";
          to = [
            {
              key_code = "return_or_enter";
              modifiers = [ "left_shift" ];
            }
          ];
          conditions = [
            {
              type = "frontmost_application_if";
              bundle_identifiers = claudeDesktop;
            }
          ];
        }
      ];
    }
  ];

  rulesFile = pkgs.writeText "karabiner-managed-rules.json" (builtins.toJSON rules);

  emptyConfig = pkgs.writeText "karabiner-empty.json" (
    builtins.toJSON {
      profiles = [
        {
          name = "Default profile";
          selected = true;
        }
      ];
    }
  );
in
{
  homebrew.casks = [ "karabiner-elements" ];

  home-manager.users.${config.system.primaryUser} =
    { lib, ... }:
    {
      home.activation.karabinerRules = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        CONF="$HOME/.config/karabiner/karabiner.json"
        mkdir -p "$(dirname "$CONF")"
        [ -L "$CONF" ] && rm -f "$CONF"
        [ -s "$CONF" ] || install -m 644 ${emptyConfig} "$CONF"
        ${pkgs.jq}/bin/jq --slurpfile managed ${rulesFile} '
          ($managed[0] | map(.description)) as $owned
          | .profiles |= map(
              .complex_modifications.rules =
                ([(.complex_modifications.rules // [])[]
                  | select(.description as $d | $owned | index($d) | not)]
                 + $managed[0]))
        ' "$CONF" > "$CONF.tmp" && mv -f "$CONF.tmp" "$CONF"
        chmod 644 "$CONF"
      '';
    };
}
