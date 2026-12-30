{ lib, pkgs, ... }:

let
  azuki = pkgs.runCommand "azuki" {
    nativeBuildInputs = [ (pkgs.python3.withPackages (p: [ p.fonttools ])) ];
  } ''
    install -d $out/share/fonts/truetype
    python3 - <<'EOF'
    import os
    from fontTools.ttLib import TTFont
    for name in ("azuki.ttf", "azukiB.ttf"):
        font = TTFont("${pkgs.azuki}/share/fonts/truetype/" + name)
        glyf = font["glyf"]
        for table in font["cmap"].tables:
            if table.isUnicode():
                table.cmap = {c: g for c, g in table.cmap.items() if chr(c).isspace() or glyf[g].numberOfContours != 0}
        font.save(os.environ["out"] + "/share/fonts/truetype/" + name)
    EOF
  '';
  deserted = pkgs.stdenv.mkDerivation {
    pname = "deserted";
    version = "0-unstable-2022-12-26";
    src = pkgs.fetchFromGitHub {
      owner = "wooosh";
      repo = "deserted-font";
      rev = "c356064b7b6973d34a2518d5ff364e58e19e7be1";
      hash = "sha256-mTgIZetgbKiXu287pxbyfKP4+fiuOD8HP7tM/uK+Cug=";
    };
    nativeBuildInputs = [ pkgs.fonttosfnt ];
    postPatch = "patchShebangs makefont";
    installPhase = ''
      install -d $out/share/fonts/misc
      fonttosfnt -o $out/share/fonts/misc/deserted.otb build/deserted-*.bdf
    '';
  };
  font = "deserted 12";
  gtk = theme: ''
    [Settings]
    gtk-cursor-theme-name=macOS
    gtk-cursor-theme-size=20
    gtk-font-name=${font}
  '' + lib.optionalString theme "gtk-theme-name=adw-gtk3-dark\n";
  mpvlink = pkgs.symlinkJoin {
    name = "mpvlink";
    paths = [
      (pkgs.writeShellApplication {
        name = "mpvlink";
        runtimeInputs = [ pkgs.mpv ];
        text = ''
          u=$(printf '%b' "$(printf '%s' "''${1#mpv:}" | sed 's/\\/\\\\/g; s/%/\\x/g')")
          case $u in
            https://watch.bin/play/*|http://10.0.0.1:8098/play/*) exec mpv --no-ytdl --force-window=immediate --save-position-on-quit -- "$u" ;;
          esac
          exit 1
        '';
      })
      (pkgs.makeDesktopItem {
        name = "mpvlink";
        desktopName = "mpv link";
        exec = "mpvlink %u";
        noDisplay = true;
        mimeTypes = [ "x-scheme-handler/mpv" ];
      })
    ];
  };
in
{
  programs.fish = {
    interactiveShellInit = ''
      test -r ~/.colors/sequences; and cat ~/.colors/sequences
      set -g fish_color_param normal
      set -g fish_color_command normal
    '';
    loginShellInit = ''
      if test -z "$DISPLAY" -a (tty) = /dev/tty1
          lucy
      end
    '';
  };

  xdg.mime.defaultApplications = lib.genAttrs (map (t: "image/${t}") [
    "avif" "bmp" "gif" "heif" "jpeg" "jpg" "jxl" "pjpeg" "png" "qoi" "svg+xml" "tiff" "tiff-fx" "webp" "x-bmp" "x-farbfeld" "x-png"
  ]) (_: "imv.desktop") // {
    "x-scheme-handler/mpv" = "mpvlink.desktop";
  };

  services.graphical-desktop.enable = true;
  services.speechd.enable = false;

  programs.foot = {
    enable = true;
    package = pkgs.foot.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./foot.patch ];
    });
    settings = {
      main = {
        font = "azuki_font:pixelsize=17, Courier Prime:pixelsize=16";
        font-bold = "azukifontB:pixelsize=17, Courier Prime:bold:pixelsize=16";
        pad = "6x1";
        resize-by-cells = "no";
        ruled = "0.45";
      };
      cursor = {
        style = "beam";
        blink = "yes";
        blink-rate = 1000;
      };
      key-bindings = {
        ruled-toggle = "Control+Shift+l";
        ruled-dashed-toggle = "Control+Shift+d";
      };
    };
  };

  environment.etc."mpv/input.conf".text = ''
    h seek -5 exact
    l seek 5 exact
    LEFT seek -5 exact
    RIGHT seek 5 exact
    H seek -60
    L seek 60
    j add volume -2
    k add volume 2
    s cycle sub
    S cycle sub down
    a cycle audio
    i seek 85
    p screenshot
    q quit-watch-later
    TAB script-binding select/menu
  '';

  environment.etc."xdg/gtk-3.0/settings.ini".text = gtk true;
  environment.etc."xdg/gtk-4.0/settings.ini".text = gtk false;

  programs.dconf.profiles.user.databases = [{
    settings."org/gnome/desktop/interface" = {
      cursor-size = lib.gvariant.mkInt32 20;
      cursor-theme = "macOS";
      font-name = font;
      gtk-theme = "adw-gtk3-dark";
    };
  }];

  qt = {
    enable = true;
    platformTheme = "kde";
    style = "breeze";
  };

  fonts.packages = [ azuki deserted ];

  fonts.fontconfig.defaultFonts = {
    serif = [ "deserted" "Libertinus Serif" ];
    sansSerif = [ "deserted" "Libertinus Serif" ];
    monospace = [ "deserted" "Courier Prime" ];
  };

  boot.kernel.sysctl = {
    "vm.swappiness" = 180;
    "vm.page-cluster" = 0;
  };

  environment.sessionVariables = {
    XCURSOR_THEME = "macOS";
    XCURSOR_SIZE = "20";
    QT_CURSOR_SIZE = "20";
  };

  environment.systemPackages = [
    pkgs.adw-gtk3
    pkgs.apple-cursor
    mpvlink
  ];

  home.files.".icons/macOS".source = "${pkgs.apple-cursor}/share/icons/macOS";
  home.files.".local/share/icons/macOS".source = "${pkgs.apple-cursor}/share/icons/macOS";
  home.files.".icons/default/index.theme".text = ''
    [Icon Theme]
    Name=Default
    Comment=Default Cursor Theme
    Inherits=macOS
  '';
}
