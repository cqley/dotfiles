{ config, pkgs, bin, ... }:

let
  pass = bin.go "pass" ./pass;
  zbar = pkgs.zbar.override {
    enableVideo = false;
    withXorg = false;
    enableDbus = false;
  };
  words = pkgs.runCommand "words" { } ''
    cut -f2 ${pkgs.python3Packages.diceware}/lib/${pkgs.python3.libPrefix}/site-packages/diceware/wordlists/wordlist_en_eff.txt > $out
  '';
  agent = pkgs.writeText "gpg-agent.conf" ''
    default-cache-ttl 0
    max-cache-ttl 0
    ignore-cache-for-signing
    no-allow-external-cache
    allow-loopback-pinentry
  '';
  conf = pkgs.writeText "gpg.conf" ''
    no-auto-key-retrieve
    auto-key-locate local
    no-secmem-warning
  '';
  setup = pkgs.writeShellScript "passsetup" ''
    set -eu
    PATH=${pkgs.lib.makeBinPath [ pkgs.coreutils pkgs.git ]}
    umask 0007
    cd /var/lib/pass
    install -d -m 0700 gnupg
    install -m 0600 ${agent} gnupg/gpg-agent.conf
    install -m 0600 ${conf} gnupg/gpg.conf
    [ -f store.git/HEAD ] || git init -q --bare --shared=group -b main store.git
    for k in receive.denyNonFastForwards receive.denyDeletes receive.fsckObjects transfer.fsckObjects; do
      git --git-dir store.git config "$k" true
    done
    git --git-dir store.git config receive.autogc false
    git --git-dir store.git config core.sharedRepository group
    rm -rf store.git/hooks
    mkdir store.git/hooks
    chmod 3770 store.git
    chmod 2750 store.git/hooks
    [ ! -d store.git/info ] || chmod 2750 store.git/info
    for f in config HEAD description info/exclude; do
      [ ! -f "store.git/$f" ] || chmod 0640 "store.git/$f"
    done
  '';
  prep = pkgs.writeShellScript "passprep" ''
    exec ${pkgs.util-linux}/bin/setpriv --reuid=pass --regid=pass --init-groups --no-new-privs -- ${setup}
  '';
  crx = pkgs.fetchurl {
    url = "https://github.com/browserpass/browserpass-extension/releases/download/3.13.0/browserpass-github-3.13.0.crx";
    hash = "sha256-ovdWTW/B+lhIG/xaD650YX42pyRP9532Cp2km8IKdec=";
  };
  update = pkgs.writeText "update.xml" ''
    <?xml version="1.0" encoding="UTF-8"?>
    <gupdate xmlns="http://www.google.com/update2/response" protocol="2.0">
      <app appid="pjmbgaakjkbhpopmakjoedenlfdmcdgm">
        <updatecheck codebase="https://pass.bin/ext/browserpass.crx" version="3.13.0"/>
      </app>
    </gupdate>
  '';
  ext = pkgs.linkFarm "browserpass" {
    "browserpass.crx" = crx;
    "update.xml" = update;
  };
in
{
  network.services.pass = {
    site = "pass";
    data.pass = "/var/lib/pass";
  };

  users.users.pass = {
    isSystemUser = true;
    group = "pass";
    home = "/var/lib/pass";
  };
  users.groups.pass = { };
  users.users.cat.extraGroups = [ "pass" ];

  programs.git = {
    enable = true;
    config.safe.directory = "/var/lib/pass/store.git";
  };

  systemd.sockets.pass = bin.socket [ "/run/pass.sock" ];

  systemd.services.pass = {
    wantedBy = [ "multi-user.target" ];
    requires = [ "pass.socket" ];
    after = [ "pass.socket" ];
    path = [ pkgs.git pkgs.gnupg zbar pkgs.qrencode ];
    environment = {
      HOME = "/var/lib/pass";
      GNUPGHOME = "/var/lib/pass/gnupg";
      PASS_STORE = "/var/lib/pass/store.git";
      PASS_WORDS = "${words}";
      PASS_ORIGINS = config.network.origins.pass;
    };
    serviceConfig = bin.sandbox // {
      ExecStartPre = "+${prep}";
      ExecStart = "${pass}/bin/pass";
      User = "pass";
      Group = "pass";
      StateDirectory = "pass";
      StateDirectoryMode = "0750";
      WorkingDirectory = "/var/lib/pass";
      UMask = "0007";
      Restart = "on-failure";
      PrivateNetwork = true;
      IPAddressDeny = "any";
      RestrictAddressFamilies = [ "AF_UNIX" ];
      MemoryDenyWriteExecute = true;
      SystemCallFilter = [ "@system-service" "@memlock" "~@privileged" ];
      NoExecPaths = [ "/" ];
      ExecPaths = [ "/nix/store" ];
      LimitCORE = 0;
      MemoryMax = "512M";
      MemorySwapMax = 0;
    };
  };

  services.nginx.virtualHosts."pass" = {
    extraConfig = "client_max_body_size 13m;";
    locations."/assets/".alias = "/etc/assets/";
    locations."/ext/".alias = "${ext}/";
    locations."/".proxyPass = "http://unix:/run/pass.sock";
  };
}
