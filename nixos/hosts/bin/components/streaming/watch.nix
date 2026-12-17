{ config, bin, ... }:

let
  watch = bin.go "watch" ./watch;
in
{
  network.services.watch = {
    site = "watch";
    group = "streaming";
  };

  systemd.sockets.watch = bin.socket [ "/run/watch.sock" ];

  systemd.services.watch = {
    wantedBy = [ "multi-user.target" ];
    requires = [ "watch.socket" ];
    after = [ "watch.socket" "aiostreams.service" ];
    environment.WATCH_ORIGINS = config.network.origins.watch;
    serviceConfig = bin.sandbox // {
      ExecStart = "${watch}/bin/watch";
      LoadCredential = [ "addon:/var/lib/watchkey/addon" ];
      DynamicUser = true;
      StateDirectory = "watch";
      UMask = "0077";
      Restart = "on-failure";
      RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" ];
      IPAddressAllow = [ "10.0.0.1" ];
      IPAddressDeny = bin.outside;
      MemoryMax = "512M";
      MemoryDenyWriteExecute = true;
      SystemCallFilter = [ "@system-service" "~@privileged" ];
    };
  };

  services.nginx.virtualHosts."watch" = {
    extraConfig = ''
      if ($http_sec_fetch_site = cross-site) { return 403; }
      if ($request_method !~ ^(GET|HEAD)$) { return 405; }
    '';
    locations."/assets/".alias = "/etc/assets/";
    locations."/" = {
      proxyPass = "http://unix:/run/watch.sock";
      extraConfig = ''
        proxy_set_header X-Origin $scheme://$http_host;
        proxy_buffering off;
        proxy_read_timeout 1h;
        proxy_send_timeout 1h;
      '';
    };
  };
}
