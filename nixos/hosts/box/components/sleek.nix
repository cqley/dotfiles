{ pkgs, ... }:

let
  cursor = { theme = "BreezeX-Light"; size = "22"; };

  hyprbars = pkgs.hyprlandPlugins.hyprbars.overrideAttrs (old: {
    pname = "hyprbars-sleek";
    patches = (old.patches or [ ]) ++ [ ./sleek/hyprbars.patch ];
    patchFlags = [ "-p2" ];
  });

  breezex = pkgs.stdenvNoCC.mkDerivation {
    pname = "breezex-cursor";
    version = "2.0.1";
    src = pkgs.fetchzip {
      url = "https://github.com/ful1e5/BreezeX_Cursor/releases/download/v2.0.1/BreezeX-Light.tar.xz";
      sha256 = "0rpkbl09s0x6bkxvmil6si9ap1v72h6izpi9xc2g2yyd8lq4ivdq";
    };
    installPhase = ''
      install -dm755 $out/share/icons/BreezeX-Light
      cp -r . $out/share/icons/BreezeX-Light/
    '';
  };

  xsettings = pkgs.writeText "xsettings" ''
    Gtk/CursorThemeName "${cursor.theme}"
    Gtk/CursorThemeSize ${cursor.size}
  '';

  xresources = pkgs.writeText "xresources" ''
    Xcursor.theme: ${cursor.theme}
    Xcursor.size: ${cursor.size}
  '';

  x11 = pkgs.writeShellScript "x11" ''
    for _ in $(seq 40); do
      ${pkgs.xrdb}/bin/xrdb -merge ${xresources} 2>/dev/null && break
      sleep 0.5
    done
    exec ${pkgs.xsettingsd}/bin/xsettingsd -c ${xsettings}
  '';

  launcher = pkgs.writeShellScriptBin "hyprland-sleek" ''
    export XCURSOR_THEME=${cursor.theme} XCURSOR_SIZE=${cursor.size} QT_CURSOR_SIZE=${cursor.size}
    exec start-hyprland -- --config "$HOME/.config/hypr/hyprland-sleek.lua"
  '';
in
{
  environment.systemPackages = [ launcher breezex ];

  home.files.".icons/BreezeX-Light".source = "${breezex}/share/icons/BreezeX-Light";
  home.files.".local/share/icons/BreezeX-Light".source = "${breezex}/share/icons/BreezeX-Light";

  home.files.".config/hypr/hyprland-sleek.lua".text = ''
    dofile((os.getenv("HOME") or "") .. "/.config/hypr/hyprland.lua")

    local hl = hl

    local face, background = "ffffff", "000000"
    local ok, colors = pcall(dofile, (os.getenv("HOME") or "") .. "/.colors/colors.lua")
    if ok and colors and colors.accent then face = colors.accent:gsub("#", "") end
    if ok and colors and colors.background then background = colors.background:gsub("#", "") end

    local function mix(a, b, quarters)
        local out = ""
        for i = 1, 5, 2 do
            local x, y = tonumber(a:sub(i, i + 1), 16), tonumber(b:sub(i, i + 1), 16)
            out = out .. string.format("%02x", math.max(0, math.min(255, (x * 4 + (y - x) * quarters + 2) // 4)))
        end
        return "rgb(" .. out .. ")"
    end

    local accent = mix(face, background, 0)
    local line = mix(face, background, 1)

    hl.plugin.load("${hyprbars}/lib/libhyprbars.so")

    hl.config({
        plugin = {
            borders_plus_plus = {
                add_borders = 2,
                ["col.border_1"] = line,
                border_size_1 = 1,
                ["col.border_2"] = accent,
                border_size_2 = 3,
            },
            hyprbars = {
                bar_height = 18,
                bar_center_extra = 3,
                bar_color = accent,
                bar_text_font = "Inter",
                bar_text_size = 11,
                bar_text_align = "left",
                bar_padding = 7,
                bar_button_padding = 0,
                ["col.text"] = mix(background, background, 0),
                hover_button_color = mix(face, background, 3),
                bar_precedence_over_border = false,
            },
        },
    })

    if hl.plugin.hyprbars then
        hl.plugin.hyprbars.add_button({
            bg_color = mix(face, background, 2), fg_color = accent,
            size = 7, icon = "", action = "hyprctl dispatch 'hl.dsp.window.close()'",
        })
    end

    hl.on("hyprland.start", function()
        hl.exec_cmd("hyprctl setcursor ${cursor.theme} ${cursor.size}")
        hl.exec_cmd("${x11}")
    end)
  '';
}
