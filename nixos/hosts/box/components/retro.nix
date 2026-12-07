{ pkgs, ... }:

let
  cursor = { theme = "plan9"; size = 14; };
  size = toString cursor.size;

  colors = {
    white = "ffffff";
    light = "dfdfdf";
    face = "c0c0c0";
    dark = "808080";
    shadow = "000000";
    text = "000000";
  };

  roles = [ "white" "light" "face" "dark" "shadow" "text" ];
  defaults = pkgs.lib.concatMapStrings (r: "${r} ${colors.${r}}\n") roles;

  palette = pkgs.writeShellScriptBin "palette" ''
    dir=''${XDG_STATE_HOME:-$HOME/.local/state}/retro
    file=$dir/palette
    auto=$dir/auto
    current() { if [ -f "$file" ]; then cat "$file"; else printf '${defaults}'; fi; }
    valid() { printf %s "$1" | grep -Eqx '[0-9a-f]{6}'; }
    lower() { printf %s "''${1#\#}" | tr A-F a-f; }
    mix() {
      ${pkgs.gawk}/bin/gawk -v a="$1" -v b="$2" -v k="$3" 'BEGIN {
        for (i = 1; i <= 5; i += 2) {
          x = strtonum("0x" substr(a, i, 2)); y = strtonum("0x" substr(b, i, 2))
          printf "%02x", int(x + (y - x) * k + 0.5)
        }
      }'
    }
    bright() {
      ${pkgs.gawk}/bin/gawk -v a="$1" 'BEGIN {
        l = 0.299 * strtonum("0x" substr(a, 1, 2)) + 0.587 * strtonum("0x" substr(a, 3, 2)) + 0.114 * strtonum("0x" substr(a, 5, 2))
        exit !(l > 150)
      }'
    }
    reload() { [ -z "$HYPRLAND_INSTANCE_SIGNATURE" ] || hyprctl reload > /dev/null; }
    accent() { sed -n 's/^ *accent = "#\([0-9a-fA-F]\{6\}\)".*/\1/p' "$HOME/.colors/colors.lua" 2> /dev/null | tr A-F a-f; }
    roles() {
      new=$(current)
      while [ $# -gt 0 ]; do
        hex=$(lower "$2")
        printf '%s\n' "$new" | grep -q "^$1 " || { echo "no role $1"; exit 1; }
        valid "$hex" || { echo "bad color $2"; exit 1; }
        new=$(printf '%s\n' "$new" | sed "s/^$1 .*/$1 $hex/")
        shift 2
      done
      get() { printf '%s\n' "$new" | sed -n "s/^$1 //p"; }
      mkdir -p "$dir"
      ${pkgs.imagemagick}/bin/magick ${./retro/border.png} -colorspace sRGB -type TrueColorAlpha \
        -fill "#010203" -opaque "#ffffff" \
        -fill "#020304" -opaque "#dfdfdf" \
        -fill "#030405" -opaque "#c0c0c0" \
        -fill "#040506" -opaque "#808080" \
        -fill "#050607" -opaque "#000000" \
        -fill "#$(get white)" -opaque "#010203" \
        -fill "#$(get light)" -opaque "#020304" \
        -fill "#$(get face)" -opaque "#030405" \
        -fill "#$(get dark)" -opaque "#040506" \
        -fill "#$(get shadow)" -opaque "#050607" \
        "PNG32:$dir/border.new" || exit 1
      mv "$dir/border.new" "$dir/border.png"
      printf '%s\n' "$new" > "$file"
    }
    main() {
      m=$(lower "$1")
      valid "$m" || { echo "bad color $1"; exit 1; }
      if bright "$m"; then text=$(mix "$m" 000000 0.85); else text=$(mix "$m" ffffff 0.9); fi
      roles light "$m" white "$(mix "$m" ffffff 0.4)" face "$(mix "$m" ffffff 0.15)" \
        dark "$(mix "$m" 000000 0.45)" shadow "$(mix "$m" 000000 0.8)" text "$text"
    }
    case $1 in
      "")
        current
        [ ! -f "$auto" ] || echo auto
        ;;
      reset)
        rm -f "$file" "$auto" "$dir/border.png"
        reload
        ;;
      auto)
        a=$(accent)
        [ -n "$a" ] || { echo "no accent in ~/.colors"; exit 1; }
        main "$a"
        echo "$a" > "$auto"
        reload
        ;;
      sync)
        [ -f "$auto" ] || exit 0
        a=$(accent)
        [ -n "$a" ] && [ "$a" != "$(cat "$auto")" ] || exit 0
        main "$a"
        echo "$a" > "$auto"
        reload
        ;;
      main)
        main "$2"
        rm -f "$auto"
        reload
        ;;
      *)
        roles "$@"
        rm -f "$auto"
        reload
        ;;
    esac
  '';

  hyprbars = pkgs.hyprlandPlugins.hyprbars.overrideAttrs (old: {
    pname = "hyprbars-retro";
    patches = (old.patches or [ ]) ++ [ ./retro/hyprbars.patch ];
    patchFlags = [ "-p2" ];
  });

  imgborders = pkgs.hyprlandPlugins.mkHyprlandPlugin {
    pluginName = "imgborders";
    version = "0.57";
    src = pkgs.fetchzip {
      url = "https://codeberg.org/zacoons/imgborders/archive/a4cc5c7f15c98762611e80f4feb8f2e63fed44e2.tar.gz";
      sha256 = "1gwyhgdah7rlfq07amk4hrnzp44x70p1yqx032qk2yvbny145qg8";
    };
    patches = [ ./retro/imgborders.patch ];
    nativeBuildInputs = [ pkgs.cmake pkgs.pkg-config ];
    buildInputs = [ pkgs.pango pkgs.cairo ];
    env.NIX_CFLAGS_COMPILE = "-Dg_pGlobalState=g_pImgbGlobalState -DSGlobalState=SImgbGlobalState -DPHANDLE=IMGB_PHANDLE";
    meta = { };
  };

  plan9 = pkgs.stdenvNoCC.mkDerivation {
    pname = "xcursor-plan9";
    version = "0.2-${size}";
    src = pkgs.fetchFromGitHub {
      owner = "wintermute-cell";
      repo = "xcursor-plan9";
      rev = "e0a605c16aff63f8eb958a8415441bf82de09245";
      sha256 = "sha256-74ykNDuknGdP6j+cS4ePtGTkGGLqQdpu54TuG7262QI=";
    };
    nativeBuildInputs = [ pkgs.imagemagick pkgs.xcursorgen ];
    buildPhase = ''
      cd src
      for def in *.in; do
        name=''${def%.in}
        cp "$def" "$name.gen"
        while read -r sz xh yh png delay; do
          [ -n "$png" ] || continue
          n=$(( (sz * ${size} + 8) / 16 ))
          magick "$png" -resize "''${n}x''${n}" "s$n-$png"
          echo "$n $(( (xh * n + sz / 2) / sz )) $(( (yh * n + sz / 2) / sz )) s$n-$png $delay" >> "$name.gen"
        done < "$def"
        xcursorgen "$name.gen" "../cursors/$name"
      done
      cd ..
    '';
    installPhase = ''
      install -dm755 $out/share/icons/plan9
      cp -r cursors cursor.theme index.theme $out/share/icons/plan9/
      cd $out/share/icons/plan9/cursors
      alias() { t=$1; shift; for n in "$@"; do [ -e "$n" ] || ln -s "$t" "$n"; done; }
      alias left_ptr arrow top_left_arrow context-menu copy alias dnd-copy dnd-link dnd-none zoom-in zoom-out
      alias hand2 pointer pointing_hand
      alias watch wait
      alias circle not-allowed no-drop forbidden crossed_circle dnd-no-drop
      alias openhand grab
      alias sb_v_double_arrow n-resize s-resize ns-resize size_ver v_double_arrow top_side bottom_side
      alias sb_h_double_arrow e-resize w-resize ew-resize size_hor h_double_arrow left_side right_side
      alias sizing ne-resize sw-resize nesw-resize size_bdiag top_right_corner bottom_left_corner \
        nw-resize se-resize nwse-resize size_fdiag top_left_corner bottom_right_corner
      alias fleur all-resize
      for n in left_ptr hand2 watch circle openhand sb_v_double_arrow sb_h_double_arrow sizing fleur; do
        [ -e "$n" ] || { echo "plan9: $n missing" >&2; exit 1; }
      done
    '';
  };

  xsettings = pkgs.writeText "xsettings" ''
    Gtk/CursorThemeName "${cursor.theme}"
    Gtk/CursorThemeSize ${size}
  '';

  xresources = pkgs.writeText "xresources" ''
    Xcursor.theme: ${cursor.theme}
    Xcursor.size: ${size}
  '';

  x11 = pkgs.writeShellScript "x11" ''
    for _ in $(seq 40); do
      ${pkgs.xrdb}/bin/xrdb -merge ${xresources} 2>/dev/null && break
      sleep 0.5
    done
    exec ${pkgs.xsettingsd}/bin/xsettingsd -c ${xsettings}
  '';

  launcher = pkgs.writeShellScriptBin "hyprland-retro" ''
    export XCURSOR_THEME=${cursor.theme} XCURSOR_SIZE=${size} QT_CURSOR_SIZE=${size}
    exec start-hyprland -- --config "$HOME/.config/hypr/hyprland-retro.lua"
  '';
in
{
  environment.systemPackages = [ launcher palette plan9 ];

  home.files.".icons/plan9".source = "${plan9}/share/icons/plan9";
  home.files.".local/share/icons/plan9".source = "${plan9}/share/icons/plan9";

  home.files.".config/hypr/hyprland-retro.lua".text = ''
    dofile((os.getenv("HOME") or "") .. "/.config/hypr/hyprland.lua")

    local hl = hl

    local state = (os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "") .. "/.local/state")) .. "/retro"
    local c = { ${pkgs.lib.concatMapStringsSep ", " (r: "${r} = \"${colors.${r}}\"") roles} }
    local function slurp(path)
        local f = io.open(path)
        if not f then return nil end
        local s = f:read("*a")
        f:close()
        return s
    end
    local auto = slurp(state .. "/auto")
    if auto then
        local accent = ("\n" .. (slurp((os.getenv("HOME") or "") .. "/.colors/colors.lua") or "")):match('\n%s*accent = "#(%x%x%x%x%x%x)"')
        if accent and accent:lower() ~= auto:match("%x+") then
            os.execute("${palette}/bin/palette sync > /dev/null 2>&1 &")
        end
    end
    local file = io.open(state .. "/palette")
    if file then
        for role, hex in file:read("*a"):gmatch("(%a+) (%x+)") do
            if c[role] and #hex == 6 then c[role] = hex end
        end
        file:close()
    end
    local border = "${./retro/border.png}"
    local custom = io.open(state .. "/border.png")
    if custom then
        custom:close()
        border = state .. "/border.png"
    end

    hl.plugin.load("${hyprbars}/lib/libhyprbars.so")
    hl.plugin.load("${imgborders}/lib/libimgborders.so")

    hl.config({
        misc = { disable_autoreload = true },
        plugin = {
            borders_plus_plus = { add_borders = 0 },
            hyprbars = {
                bar_height = 22,
                bar_color = "rgb(" .. c.light .. ")",
                bar_text_font = "Courier Prime",
                bar_text_size = 11,
                bar_text_align = "left",
                bar_padding = 0,
                bar_button_padding = 0,
                ["col.text"] = "rgb(" .. c.text .. ")",
                ["col.white"] = "rgb(" .. c.white .. ")",
                ["col.light"] = "rgb(" .. c.light .. ")",
                ["col.dark"] = "rgb(" .. c.dark .. ")",
                ["col.shadow"] = "rgb(" .. c.shadow .. ")",
                bar_precedence_over_border = false,
            },
            imgborders = {
                image = border,
                sizes = 30,
                insets = 24,
                scale = 1.0,
                smooth = false,
                blur = false,
            },
        },
    })

    if hl.plugin.hyprbars then
        local function button(icon, action)
            hl.plugin.hyprbars.add_button({
                bg_color = "rgba(00000000)", fg_color = "rgb(" .. c.text .. ")",
                size = 28, icon = icon, action = action,
            })
        end
        button("X", "hyprctl dispatch 'hl.dsp.window.close()'")
        button("[]", "hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = 0 })'")
        button("≡", "hyprctl dispatch 'hl.dsp.window.float({ action = \"toggle\" })'")
    end

    hl.on("hyprland.start", function()
        hl.exec_cmd("hyprctl setcursor ${cursor.theme} ${size}")
        hl.exec_cmd("${x11}")
    end)
  '';
}
