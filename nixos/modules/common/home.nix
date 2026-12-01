{ config, lib, pkgs, ... }:

let
  cfg = config.home;

  file = lib.types.submodule ({ name, config, ... }: {
    options = {
      text = lib.mkOption {
        type = lib.types.nullOr lib.types.lines;
        default = null;
      };
      source = lib.mkOption {
        type = lib.types.path;
      };
    };
    config.source = lib.mkIf (config.text != null)
      (pkgs.writeText (lib.strings.sanitizeDerivationName (baseNameOf name)) config.text);
  });

  links = pkgs.writeText "home" (lib.concatStrings
    (lib.mapAttrsToList (path: f: "${path}\t${f.source}\n") cfg.files));

  apply = pkgs.writeShellScript "home" ''
    set -eu
    cd "$HOME"
    tab="$(printf '\t')"
    state=.local/state/home
    mkdir -p "$state"
    touch "$state/links"

    awk -F '\t' 'NR == FNR { keep[$1]; next } !($1 in keep)' ${links} "$state/links" |
    while IFS="$tab" read -r path old; do
      if [ "$(readlink "$path" || true)" = "$old" ]; then
        rm "$path"
        rmdir -p --ignore-fail-on-non-empty "$(dirname "$path")" 2>/dev/null || true
      fi
    done

    while IFS="$tab" read -r path new; do
      mkdir -p "$(dirname "$path")"
      if [ -d "$path" ] && [ ! -L "$path" ]; then
        echo "home: $path is a folder, left alone" >&2
        continue
      fi
      ln -sfnT "$new" "$path"
    done < ${links}

    cat ${links} > "$state/links"

    ${lib.concatMapStrings (d: "mkdir -p ${lib.escapeShellArg d}\n") cfg.dirs}
    ${cfg.run}
  '';
in
{
  options.home = {
    files = lib.mkOption {
      type = lib.types.attrsOf file;
      default = { };
    };
    dirs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
    };
    run = lib.mkOption {
      type = lib.types.lines;
      default = "";
    };
  };

  config.systemd.services.home = {
    description = "home of cat";
    wantedBy = [ "multi-user.target" ];
    before = [ "systemd-user-sessions.service" ];
    path = [ pkgs.gawk ];
    environment.HOME = config.users.users.cat.home;
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "cat";
      ExecStart = apply;
    };
  };
}
