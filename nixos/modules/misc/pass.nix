{ pkgs, ... }:

let
  real = pkgs.pass-wayland.withExtensions (e: [ e.pass-otp ]);
  tools = pkgs.lib.makeBinPath [ pkgs.coreutils pkgs.git pkgs.openssh pkgs.util-linux ];
  sync = pkgs.writeShellScript "passsync" ''
    PATH=${tools}:$PATH
    store=''${PASSWORD_STORE_DIR:-$HOME/.password-store}
    g() { timeout 20 git -C "$store" "$@"; }
    pull() {
      if [ ! -d "$store/.git" ]; then
        timeout 30 git clone -q bin:/var/lib/pass/store.git "$store" 2>/dev/null || { echo "pass: can not clone from bin" >&2; return 1; }
        return 0
      fi
      [ ! -d "$store/.git/rebase-merge" ] && [ ! -d "$store/.git/rebase-apply" ] || g rebase --abort 2>/dev/null
      g fetch -q 2>/dev/null || { echo "pass: offline, using the local copy" >&2; return 1; }
      g rebase -q --autostash @{u} >/dev/null 2>&1 && return 0
      g rebase --abort 2>/dev/null
      echo "pass: clashes with bin, kept the local copy" >&2
      return 1
    }
    push() {
      [ -d "$store/.git" ] && [ -n "$(g rev-list @{u}..HEAD 2>/dev/null)" ] || return 0
      g push -q 2>/dev/null && return 0
      pull && g push -q 2>/dev/null && return 0
      echo "pass: not synced, will push next time" >&2
      return 1
    }
    mkdir -p "$(dirname "$store")"
    exec 9>"''${XDG_RUNTIME_DIR:-/tmp}/passsync.lock"
    flock -w 60 9 || exit 1
    for step in "$@"; do $step; done
  '';
  wrapper = pkgs.writeShellScriptBin "pass" ''
    ${sync} pull
    ${real}/bin/pass "$@"
    status=$?
    ${sync} push
    exit $status
  '';
  choose = pkgs.writeShellScript "passchoose" ''
    PATH=${pkgs.lib.makeBinPath [ pkgs.coreutils pkgs.findutils pkgs.gnused pkgs.gnugrep pkgs.fzf pkgs.wtype pkgs.util-linux real ]}
    store=''${PASSWORD_STORE_DIR:-$HOME/.password-store}
    cd "$store" 2>/dev/null || { echo "no store yet"; sleep 2; exit 1; }
    out=$(find . -path ./.git -prune -o -name '*.gpg' -print | sed 's|^\./||; s|\.gpg$||' | sort -f | fzf --expect=ctrl-l,ctrl-o --prompt='pass ' --no-info --reverse --header='enter password  ctrl-l login  ctrl-o 2fa') || exit 0
    key=$(printf '%s\n' "$out" | sed -n 1p)
    name=$(printf '%s\n' "$out" | sed -n 2p)
    [ -n "$name" ] || exit 0
    case $key in
      ctrl-o) text=$(pass otp -- "$name") ;;
      ctrl-l) text=$(pass show -- "$name" | sed 1d | grep -i -m1 -E '^(login|user|username|email) *:' | sed 's/^[^:]*: \{0,1\}//') ;;
      *) text=$(pass show -- "$name" | sed -n 1p) ;;
    esac
    [ -n "$text" ] || { echo "nothing to type"; sleep 2; exit 1; }
    printf %s "$text" | setsid -f sh -c 'sleep 0.3; wtype -'
  '';
  pick = pkgs.writeShellScriptBin "passpick" ''
    exec ${pkgs.kitty}/bin/kitty --class passpick -o remember_window_size=no -o initial_window_width=60c -o initial_window_height=16c -e ${choose}
  '';
in
{
  environment.systemPackages = [
    (pkgs.symlinkJoin {
      name = "pass";
      paths = [ wrapper real ];
    })
    pick
  ];

  systemd.user.services.passsync = {
    description = "pass store sync";
    wantedBy = [ "default.target" ];
    startAt = "*:0/5";
    environment.GIT_SSH_COMMAND = "ssh -o BatchMode=yes -o ConnectTimeout=10";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${sync} pull push";
      SuccessExitStatus = "0 1";
    };
  };

  environment.etc = builtins.listToAttrs (builtins.concatMap (dir: [
    {
      name = "${dir}/native-messaging-hosts/com.github.browserpass.native.json";
      value.source = "${pkgs.browserpass}/lib/browserpass/hosts/chromium/com.github.browserpass.native.json";
    }
    {
      name = "${dir}/policies/managed/browserpass.json";
      value.text = builtins.toJSON {
        ExtensionInstallForcelist = [ "pjmbgaakjkbhpopmakjoedenlfdmcdgm;https://pass.bin/ext/update.xml" ];
      };
    }
  ]) [ "chromium" "opt/chrome" "opt/brave" "opt/vivaldi" ]);

  programs.firefox.nativeMessagingHosts.packages = [ pkgs.browserpass ];

  programs.gnupg.agent = {
    enable = true;
    pinentryPackage = pkgs.pinentry-qt;
  };
}
