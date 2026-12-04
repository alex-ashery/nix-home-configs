{ config, lib, pkgs, ... }:

let
  cfg = config.modules.crit;
  # Codex follows skill-directory symlinks but skips a symlinked SKILL.md.
  sharedSkill = name: pkgs.runCommand "${name}-skill" { } ''
    mkdir -p "$out"
    cp ${./skills + "/${name}/SKILL.md"} "$out/SKILL.md"
    cp ${cfg.package.src}/integrations/codex/skills/${name}/SKILL.md "$out/codex.md"
    cp ${cfg.package.src}/integrations/claude-code/skills/${name}/SKILL.md "$out/claude-code.md"
  '';
  # Crit resolves one hook per finish based on approval state, so both names
  # point at the same script and it branches on the payload.
  onFinishHook = pkgs.writeShellApplication {
    name = "crit-on-finish";
    runtimeInputs = with pkgs; [ coreutils findutils jq ];
    text = builtins.readFile ./hooks/on-finish.sh;
  };
in
{
  imports = [ ../llm-cli ];

  options.modules.crit.package = lib.mkOption {
    type = lib.types.package;
    description = "Crit package selected by the calling profile.";
  };

  config = {
    home.packages = [ cfg.package ];
    modules.llmCli.skills = {
      crit = sharedSkill "crit";
      crit-cli = sharedSkill "crit-cli";
    };
    # Discovered by Crit under ~/.crit/hooks; no hooks config entry needed.
    home.file = lib.genAttrs [
      ".crit/hooks/on_finish_unresolved.sh"
      ".crit/hooks/on_finish_approved.sh"
    ] (_: { source = "${onFinishHook}/bin/crit-on-finish"; });
  };
}
