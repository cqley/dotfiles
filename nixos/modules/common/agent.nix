{ pkgs, ... }:

let
  start = pkgs.writeShellScript "start" ''
    cd ~/agent || exit 0
    host=$(< /proc/sys/kernel/hostname)
    case $host in
      bin) echo "you are on bin, the server. no root, no ssh to box or bed." ;;
      box) echo "you are on box, the desktop computer. ssh bin and ssh bed work." ;;
      bed) echo "you are on bed, the laptop. ssh bin and ssh box work." ;;
    esac
    clash=$(find . -name '*.sync-conflict-*')
    if [ -n "$clash" ]; then
      echo "merge these copies in ~/agent into their originals first:"
      echo "$clash"
    fi
    for file in "$@"; do
      [ -f "$file" ] || continue
      echo
      cat "$file"
    done
  '';

  state = ''
    input=$(cat)
    get() { ${pkgs.jq}/bin/jq -r "$1" <<< "$input"; }
    dir=''${XDG_RUNTIME_DIR:-/tmp}/agent
    mkdir -p "$dir" || exit 0
    work=$dir/$(get .session_id)
    notes=$(cd && for path in agent $(cat agent/docs 2>/dev/null); do [ -e "$path" ] && echo "$HOME/$path"; done)
  '';

  mark = pkgs.writeShellScript "mark" ''
    ${state}
    [ -e "$work" ] && exit 0
    case $(get .tool_name) in
      Bash)
        get .tool_input.command | grep -qE 'git .*(commit|push)|nixos-rebuild switch' && touch "$work"
        ;;
      *)
        cwd=$(get .cwd)
        get '.tool_input.file_path // .tool_input.command // empty' |
          sed -nE 's/^\*\*\* (Add|Update|Delete) File: //p; /^\//p' |
          sed -E "s|^([^/])|$cwd/\1|" |
          grep -vE '^/tmp/|/\.claude/' | grep -qvF "$notes" && touch "$work"
        ;;
    esac
    exit 0
  '';

  check = pkgs.writeShellScript "check" ''
    ${state}
    [ -e "$work" ] || exit 0
    [ "$(get '.stop_hook_active == true or ((.background_tasks // []) | length > 0)')" = true ] && exit 0
    if [ -n "$(find $notes -type f -newer "$work" -print -quit 2>/dev/null)" ]; then
      rm "$work"
      exit 0
    fi
    [ -n "$(find "$work.asked" -mmin -30 2>/dev/null)" ] && exit 0
    touch "$work.asked"
    rm "$work"
    echo "you changed a project but none of its notes. if something is done, decided, broken or learned, update its notes and the todo now, then finish in one short line. if there is nothing worth noting, just say so in a few words." >&2
    exit 2
  '';

  run = command: extra: [
    { hooks = [ ({ type = "command"; timeout = 10; inherit command; } // extra) ]; }
  ];

  hooks = first: {
    SessionStart = first;
    PostToolUse = map (group: group // { matcher = "Bash|Edit|Write"; }) (run "${mark}" { });
    Stop = run "${check}" { };
  };
in
{
  environment.etc = {
    "claude-code/managed-settings.json".text = builtins.toJSON {
      autoMemoryDirectory = "~/agent/memory";
      hooks = hooks (run "${start}" { });
    };
    "codex/hooks.json".text = builtins.toJSON {
      hooks = hooks (run "${start} rules.md todo.md memory/MEMORY.md" { additionalContextLimit = 8000; });
    };
  };

  home.files = {
    ".claude/CLAUDE.md".text = ''
      @~/agent/start.md
      @~/agent/rules.md
      @~/agent/todo.md
    '';
    ".codex/AGENTS.md".source = pkgs.runCommand "agents" { } ''
      ln -s /home/cat/agent/start.md $out
    '';
  };

  services.syncthing.settings.folders.agent = {
    path = "/home/cat/agent";
    devices = [ "box" "bed" "bin" ];
  };
}
