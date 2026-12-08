{ lib, ... }:

{
  options.services.nginx.virtualHosts = lib.mkOption {
    type = lib.types.attrsOf (lib.types.submodule ({ config, ... }: {
      quic = lib.mkDefault config.enableACME;
      locations."~* /(favicon|android-chrome|safari-pinned-tab)[^/]*\\.(ico|png|gif|jpe?g|webp|svg)$" = {
        priority = 100;
        return = "404";
      };
    }));
  };

  config = {
    security.acme = {
      acceptTerms = true;
      defaults.email = "cat@1f2t.org";
    };

    services.nginx = {
      enable = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = true;
      recommendedGzipSettings = true;
      recommendedOptimisation = true;

      clientMaxBodySize = "10m";
      serverTokens = false;

      virtualHosts."1f2t.org".reuseport = true;

      appendHttpConfig = ''
        map "$https$host" $altsvc {
          default "";
          ~^on(.+\.)?1f2t\.org$ 'h3=":443"; ma=86400';
        }

        add_header Strict-Transport-Security "max-age=31536000" always;
        add_header X-Content-Type-Options "nosniff" always;
        add_header X-Frame-Options "SAMEORIGIN" always;
        add_header Referrer-Policy "same-origin" always;
        add_header Alt-Svc $altsvc always;
      '';
    };

    networking.firewall.allowedTCPPorts = [ 80 443 ];
    networking.firewall.allowedUDPPorts = [ 443 ];
  };
}
