{
  config,
  lib,
  pkgs,
  ...
}:
let
  # These fonts share code points but draw some characters differently.
  # Fontconfig otherwise picks the Korean face for all four families.
  variants = {
    ja = "JP";
    ko = "KR";
    zh-cn = "SC";
    zh-hans = "SC";
    zh-hant = "TC";
    zh-hk = "HK";
    zh-mo = "HK";
    zh-sg = "SC";
    zh-tw = "TC";
  };
  families = {
    system-ui = "Sans";
    sans-serif = "Sans";
    serif = "Serif";
    monospace = "Sans Mono";
  };
  prefer =
    language: variant:
    lib.concatMapAttrsStringSep "\n" (family: face: ''
      <match target="pattern">
        <test name="lang" compare="contains"><string>${language}</string></test>
        <test name="family"><string>${family}</string></test>
        <edit name="family" mode="prepend" binding="weak">
          <string>Noto ${face} CJK ${variant}</string>
        </edit>
      </match>
    '') families;
in
{
  # Keep /etc/locale.conf as the machine default. A fixed LANG in PAM
  # or the shell profile would overwrite the user's choice from GDM.
  environment.sessionVariables.LANG = lib.mkForce null;
  i18n = {
    extraLocales = "all";
    inputMethod.ibus.engines = with pkgs.ibus-engines; [
      bamboo
      chewing
      hangul
      libpinyin
      m17n
      mozc
    ];
  };

  # Use Flatpak's NixOS path without fontDir's unsorted X11 aliases.
  # Fontconfig would index /usr/share/fonts a second time via XDG.
  fonts.fontDir.enable = lib.mkForce false;
  environment.pathsToLink = [ "/share/X11/fonts" ];
  environment.systemPackages = [
    (pkgs.linkFarm "flatpak-fonts" (
      map (font: {
        name = "share/X11/fonts/${font.name}";
        path = "${font}/share/fonts";
      }) config.fonts.packages
    ))
  ];

  fonts.packages = [ pkgs.noto-fonts ];
  fonts.fontconfig.localConf = ''
    <fontconfig>
      ${lib.concatMapAttrsStringSep "\n" prefer variants}
    </fontconfig>
  '';
}
