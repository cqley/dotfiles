{ pkgs, ... }:

let
  rules = pkgs.writeText "mesh.nft" ''
    table inet mesh
    delete table inet mesh
    table inet mesh {
      chain input {
        type filter hook input priority -100;
        iifname "wg0" ct mark set 0x00000f41
      }
      chain output {
        type filter hook output priority -10;
        oifname "wg0" ct mark set 0x00000f41
        ip daddr 5.231.118.153 udp dport 51820 ct mark set 0x00000f41
      }
    }
  '';
in
{
  services.mullvad-vpn = {
    enable = true;
    gui.enable = true;
  };

  networking.wireguard.interfaces.wg0.fwMark = "0x6d6f6c65";

  systemd.services.mesh = {
    description = "keep wg0 open while mullvad blocks";
    wantedBy = [ "multi-user.target" ];
    before = [ "mullvad-daemon.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      ExecStart = "${pkgs.nftables}/bin/nft -f ${rules}";
      ExecStop = "${pkgs.nftables}/bin/nft delete table inet mesh";
    };
  };
}
