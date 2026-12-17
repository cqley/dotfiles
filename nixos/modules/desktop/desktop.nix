{ config, lib, pkgs, ... }:

let
  font = "Libertinus Serif 11";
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

  programs.foot = {
    enable = true;
    package = pkgs.foot.overrideAttrs (old: {
      patches = (old.patches or [ ]) ++ [ ./foot.patch ];
    });
    settings = {
      main = {
        font = "Courier Prime:size=12";
        pad = "6x6";
        resize-by-cells = "no";
        ruled = "0.45";
      };
      cursor = {
        style = "beam";
        blink = "yes";
        blink-rate = 1000;
      };
      key-bindings.ruled-toggle = "Control+Shift+l";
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

  fonts.fontconfig.defaultFonts = {
    serif = [ "Libertinus Serif" ];
    sansSerif = [ "Libertinus Serif" ];
    monospace = [ "Courier Prime" ];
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
    (pkgs.writeShellScriptBin "session" ''
      f=~/.local/state/session
      if [ -z "$1" ]; then
        [ -n "$WAYLAND_DISPLAY" ] && { s=$(cat "$f" 2>/dev/null); echo "''${s:-default}"; exit; }
        while :; do
          rm -f "$f.next"
          s=$(cat "$f" 2>/dev/null)
          if command -v "hyprland-$s" >/dev/null; then "hyprland-$s"; else start-hyprland; fi
          [ -f "$f.next" ] || exit 0
        done
      fi
      [ "$1" = default ] || command -v "hyprland-$1" >/dev/null || { echo "no session $1" >&2; exit 1; }
      mkdir -p ~/.local/state
      echo "$1" > "$f"
      [ -n "$WAYLAND_DISPLAY" ] || exec session
      touch "$f.next"
      hyprctl dispatch 'hl.dsp.exit()'
    '')
  ];

  home.files.".icons/macOS".source = "${pkgs.apple-cursor}/share/icons/macOS";
  home.files.".local/share/icons/macOS".source = "${pkgs.apple-cursor}/share/icons/macOS";
  home.files.".icons/default/index.theme".text = ''
    [Icon Theme]
    Name=Default
    Comment=Default Cursor Theme
    Inherits=macOS
  '';

  home.files.".config/hypr/.luarc.json".text = builtins.toJSON {
    diagnostics.globals = [ "hl" ];
    workspace.library = [ "${config.programs.hyprland.package}/share/hypr/stubs" ];
  };
}
