{ config, lib, pkgs, ... }:

let
  font = "Libertinus Serif 11";
  gtk = theme: ''
    [Settings]
    gtk-cursor-theme-name=macOS
    gtk-cursor-theme-size=20
    gtk-font-name=${font}
  '' + lib.optionalString theme "gtk-theme-name=adw-gtk3-dark\n";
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
          exec session
      end
    '';
  };

  xdg.mime.defaultApplications = lib.genAttrs (map (t: "image/${t}") [
    "avif" "bmp" "gif" "heif" "jpeg" "jpg" "jxl" "pjpeg" "png" "qoi" "svg+xml" "tiff" "tiff-fx" "webp" "x-bmp" "x-farbfeld" "x-png"
  ]) (_: "imv.desktop");

  environment.etc."xdg/kitty/kitty.conf".text = ''
    include ~/.colors/kitty.conf

    shell fish
    shell_integration no-cursor

    font_family Courier Prime
    font_size 12

    cursor_shape beam
    cursor_blink_interval 1
    mouse_hide_wait 0

    confirm_os_window_close 0
    remember_window_size no

    window_padding_width 6
    placement_strategy top-left
    allow_remote_control no

    background_opacity 1
    background_blur 1
    dynamic_background_opacity 1
    scrollbar_handle_opacity 0
    scrollbar_track_opacity 0
    scrollbar_track_hover_opacity 0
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

  environment.sessionVariables = {
    XCURSOR_THEME = "macOS";
    XCURSOR_SIZE = "20";
    QT_CURSOR_SIZE = "20";
  };

  environment.systemPackages = [
    pkgs.adw-gtk3
    pkgs.apple-cursor
    (pkgs.writeShellScriptBin "session" ''
      f=~/.local/state/session
      if [ -z "$1" ]; then
        s=$(cat "$f" 2>/dev/null)
        [ -n "$WAYLAND_DISPLAY" ] && { echo "''${s:-default}"; exit; }
        command -v "hyprland-$s" >/dev/null && exec "hyprland-$s"
        exec start-hyprland
      fi
      [ "$1" = default ] || command -v "hyprland-$1" >/dev/null || { echo "no session $1" >&2; exit 1; }
      mkdir -p ~/.local/state
      echo "$1" > "$f"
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
