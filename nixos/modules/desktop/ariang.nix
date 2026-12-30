{ lib, pkgs, ... }:

let
  rules = pkgs.writeText "aria2.nft" ''
    table inet aria2
    delete table inet aria2
    table inet aria2 {
      chain output {
        type filter hook output priority -20;
        meta skgid "aria2" oifname "lo" tcp sport 6800 accept
        meta skgid "aria2" oifname "wg0-mullvad" accept
        meta skgid "aria2" reject
      }
    }
  '';
in
{
  systemd.tmpfiles.rules = [
    "d /var/lib/aria2 0755 cat users -"
    "d /home/cat/downloads 0755 cat users -"
  ];

  services.aria2 = {
    enable = true;
    rpcSecretFile = "/var/lib/aria2/secret";
    settings = {
      dir = "/home/cat/downloads";
      rpc-allow-origin-all = true;
      rpc-listen-all = false;
      async-dns-server = "10.64.0.1";
      enable-dht = true;
      bt-enable-lpd = false;
      enable-peer-exchange = true;
    };
  };

  systemd.services.aria2.serviceConfig = {
    User = lib.mkForce "cat";
    Group = lib.mkForce "aria2";
    ProtectHome = lib.mkForce false;
    DynamicUser = lib.mkForce false;
    ExecStartPre = lib.mkBefore [ "+${pkgs.nftables}/bin/nft -f ${rules}" ];
    ExecStopPost = "+${pkgs.nftables}/bin/nft delete table inet aria2";
  };

  environment.systemPackages = [ pkgs.ariang ];
}
