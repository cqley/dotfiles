{ lib, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./components/wireguard.nix
    ./components/security.nix
    ./components/immich.nix
    ./components/minecraft.nix
    ./components/network/nginx.nix
    ./components/network/services.nix
    ./components/network/assets.nix
    ./components/website.nix
    ./components/dashboard.nix
    ./components/matrix.nix
    ./components/blog.nix
    ./components/music.nix
    ./components/share.nix
    ./components/notes.nix
    ./components/vault.nix
    ./components/git.nix
    ./components/streaming/jellyfin.nix
    ./components/streaming/aiostreams.nix
    ./components/streaming/watch.nix
    ../../modules/common/agent.nix
    ../../modules/common/core.nix
    ../../modules/common/names.nix
    ../../modules/common/editor.nix
    ../../modules/common/files.nix
    ../../modules/common/btop.nix
    ../../modules/common/public.nix
  ];

  boot.loader.grub = {
    enable = true;
    device = "/dev/sda";
  };

  networking.hostName = "bin";

  networking.useDHCP = false;
  networking.interfaces.ens18.ipv4.addresses = [{
    address = "5.231.118.153";
    prefixLength = 24;
  }];
  networking.interfaces.ens18.ipv6.addresses = [{
    address = "2a14:7c0:1002:12da::1";
    prefixLength = 64;
  }];
  networking.defaultGateway = {
    address = "5.231.118.1";
    interface = "ens18";
  };
  networking.defaultGateway6 = {
    address = "2a14:7c0:1000::1";
    interface = "ens18";
  };
  networking.nameservers = [ "1.1.1.1" "8.8.8.8" ];

  services.nscd.enable = false;
  services.journald = {
    settings.Journal.SystemMaxUse = "3G";
  };
  services.syncthing.guiAddress = "/home/cat/.config/syncthing/gui.sock";
  system.nssModules = lib.mkForce [];
}
