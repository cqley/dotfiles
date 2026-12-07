{ pkgs, bin, ... }:
{
  network.services.blog = {
    site = "blog";
    data.blog = "/var/lib/blog";
  };

  users.users.blog = {
    isSystemUser = true;
    group = "blog";
  };
  users.groups.blog = { };
  users.users.nginx.extraGroups = [ "blog" ];

  systemd.services.blog = {
    wantedBy = [ "multi-user.target" ];
    environment.DENO_DIR = "/var/lib/blog/.deno";
    environment.CWEBP = "${pkgs.libwebp}/bin/cwebp";
    script = ''
      exec ${pkgs.deno}/bin/deno run --no-prompt --allow-net=127.0.0.1:4600,unix:/run/blog/admin.sock --allow-read=/var/lib/blog,/run/blog,${./blog} --allow-write=/var/lib/blog,/run/blog --allow-run=${pkgs.libwebp}/bin/cwebp --allow-env=STATE_DIRECTORY,PORT,CWEBP ${./blog}/server.js
    '';
    serviceConfig = bin.sandbox // {
      User = "blog";
      Group = "blog";
      StateDirectory = "blog";
      RuntimeDirectory = "blog";
      RuntimeDirectoryMode = "0750";
      RestrictAddressFamilies = [ "AF_UNIX" "AF_INET" "AF_INET6" ];
      WorkingDirectory = "/var/lib/blog";
      Restart = "on-failure";
    };
  };

  services.nginx.virtualHosts."blog.1f2t.org" = {
    forceSSL = true;
    enableACME = true;
    locations."/assets/".alias = "/etc/assets/";
    locations."/".proxyPass = "http://127.0.0.1:4600";
  };

  services.nginx.virtualHosts."blog" = {
    extraConfig = "client_max_body_size 210m;";
    locations."/assets/".alias = "/etc/assets/";
    locations."/".proxyPass = "http://unix:/run/blog/admin.sock";
  };
}
