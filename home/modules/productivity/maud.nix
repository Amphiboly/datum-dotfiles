# home/modules/productivity/maud.nix
#
# maud (github:ikarius/maud): a Markdown reader, not an editor. Write in
# vim or Helix, keep `maud file.md` open beside it; it redraws on every
# save and jumps to the change. Not in nixpkgs; built from source in
# pkgs/maud. Added 2026-12-14 on datum, to try out.
#
# The desktop entry claims text/markdown but isn't made the default:
# that stays with xdg.nix. Its optional ~/.config/maud/config.toml is left
# to maud.
{pkgs, ...}: {
  home.packages = [(pkgs.callPackage ../../../pkgs/maud {})];
}
