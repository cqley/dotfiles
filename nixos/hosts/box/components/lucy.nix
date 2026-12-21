{ inputs, pkgs, ... }:

let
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
      ${pkgs.imagemagick}/bin/magick ${./lucy/border.png} -colorspace sRGB -type TrueColorAlpha \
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
        ;;
      auto)
        a=$(accent)
        [ -n "$a" ] || { echo "no accent in ~/.colors"; exit 1; }
        main "$a"
        echo "$a" > "$auto"
        ;;
      sync)
        [ -f "$auto" ] || exit 0
        a=$(accent)
        [ -n "$a" ] && [ "$a" != "$(cat "$auto")" ] || exit 0
        main "$a"
        echo "$a" > "$auto"
        ;;
      main)
        main "$2"
        rm -f "$auto"
        ;;
      *)
        roles "$@"
        rm -f "$auto"
        ;;
    esac
  '';

  plan9 = pkgs.stdenvNoCC.mkDerivation {
    pname = "xcursor-plan9";
    version = "0.2-14";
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
          n=$(( (sz * 14 + 8) / 16 ))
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
in
{
  imports = [ inputs.lucy.nixosModules.default ];

  environment.systemPackages = [ breezex palette plan9 ];

  home.files.".icons/BreezeX-Light".source = "${breezex}/share/icons/BreezeX-Light";
  home.files.".icons/plan9".source = "${plan9}/share/icons/plan9";
  home.files.".local/share/icons/BreezeX-Light".source = "${breezex}/share/icons/BreezeX-Light";
  home.files.".local/share/icons/plan9".source = "${plan9}/share/icons/plan9";
}
