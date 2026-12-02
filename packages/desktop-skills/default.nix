# Packages Claude Code skills as ZIP files uploadable to Claude Desktop.
#
# Claude Desktop requires:
#   my-skill.zip/my-skill/SKILL.md   (YAML frontmatter: name + description)
#
# The upload dialog matches the file name exactly: `Skill.md` is rejected
# with "Zip does not contain a SKILL.md file". Some sources use index.md
# and some lack frontmatter. This derivation normalises both.
#
# `skillsDir` is the `skills/` tree from github:yuidvg/skills.
# `skillNames` is the explicit set to package. A directory the flake adds
# is not zipped until its name is listed.
{
  pkgs,
  skillsDir,
  skillNames,
}:
let
  lib = pkgs.lib;

  # Detect the primary skill file in a directory
  mainFile =
    dir:
    let
      dirEntries = builtins.readDir dir;
    in
    if dirEntries ? "SKILL.md" then
      "SKILL.md"
    else if dirEntries ? "index.md" then
      "index.md"
    else
      builtins.throw "No SKILL.md or index.md in ${builtins.toString dir}";

  # Read the first line to decide if frontmatter already exists
  hasFrontmatter =
    file:
    let
      content = builtins.readFile file;
      firstLine = builtins.head (builtins.split "\n" content);
    in
    firstLine == "---";

  # Extract name and description from a "# Name — Description" heading
  extractMeta =
    file:
    let
      content = builtins.readFile file;
      lines = builtins.filter builtins.isString (builtins.split "\n" content);
      firstNonEmpty = builtins.head (builtins.filter (l: l != "" && l != " ") lines);
      # Strip "# " prefix
      stripped = lib.removePrefix "# " firstNonEmpty;
      # Split on " — " (em-dash) or " - "
      parts =
        if builtins.match ".*—.*" stripped != null then
          builtins.split " — " stripped
        else
          builtins.split " - " stripped;
      textParts = builtins.filter builtins.isString parts;
      name = builtins.head textParts;
      desc = if builtins.length textParts > 1 then builtins.elemAt textParts 1 else stripped;
    in
    {
      inherit name desc;
    };
in
pkgs.runCommand "desktop-skills"
  {
    nativeBuildInputs = [ pkgs.zip ];
  }
  (
    let
      # For each skill, generate shell commands to build and zip
      perSkill =
        name:
        let
          srcDir =
            let
              dir = skillsDir + "/${name}";
            in
            if builtins.pathExists dir then
              dir
            else
              builtins.throw "desktop-skills: no ${name} under ${toString skillsDir}";
          mf = mainFile srcDir;
          srcFile = srcDir + "/${mf}";
          hasFM = hasFrontmatter srcFile;
          meta = if hasFM then null else extractMeta srcFile;
        in
        ''
          echo "Packaging: ${name}"
          mkdir -p work/${name}

          # Copy all files from skill directory
          cp -R ${srcDir}/. work/${name}/

          # Name the main file SKILL.md (index.md sources are renamed).
          ${
            if mf != "SKILL.md" then
              ''
                mv work/${name}/${mf} work/${name}/SKILL.md
              ''
            else
              ""
          }

          ${
            if !hasFM then
              ''
                # Inject YAML frontmatter. The name is the directory name:
                # account skill names are lowercase-hyphen identifiers, and
                # sync-desktop-skills matches the account by this name.
                tmp=$(mktemp)
                {
                  echo "---"
                  echo 'name: "${name}"'
                  echo 'description: "${meta.desc}"'
                  echo "---"
                  echo ""
                  cat work/${name}/SKILL.md
                } > "$tmp"
                mv "$tmp" work/${name}/SKILL.md
              ''
            else
              ""
          }

          # Create ZIP: <name>.zip containing <name>/SKILL.md + resources.
          # Fixed timestamps, sorted entries and no extra fields keep the
          # bytes stable across rebuilds; sync-desktop-skills compares by hash.
          find work/${name} -exec touch -h -d '1980-01-01T00:00:00Z' {} +
          (cd work && find "${name}" | LC_ALL=C sort | TZ=UTC zip -X -q "$out/${name}.zip" -@)
        '';
    in
    ''
      mkdir -p $out work
      ${builtins.concatStringsSep "\n" (map perSkill skillNames)}
      echo ""
      echo "=== Built ${builtins.toString (builtins.length skillNames)} skill ZIPs ==="
      ls -lh $out/*.zip
    ''
  )
