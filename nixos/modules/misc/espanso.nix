{ pkgs, ... }:

let
  espanso = pkgs.espanso-wayland;
  yaml = pkgs.formats.yaml { };
  shell = trigger: cmd: {
    inherit trigger;
    replace = "{{output}}";
    vars = [{ name = "output"; type = "shell"; params.cmd = cmd; }];
  };
  file = name: shell ":${name}" "cat ${name}";
in
{
  environment.systemPackages = [ espanso ];

  systemd.user.services.espanso = {
    description = "espanso";
    wantedBy = [ "default.target" ];
    serviceConfig = {
      ExecStart = "${espanso}/bin/espanso launcher";
      Restart = "on-failure";
      RestartSec = 3;
    };
  };

  home.files.".config/espanso/config/default.yml".text = "{}\n";
  home.files.".config/espanso/match/base.yml".source = yaml.generate "base.yml" {
    matches = map file [ "e1" "e2" "e3" "e4" "e5" ]
      ++ [ (shell ":date" "date +%Y-%m-%d") ]
      ++ map file [ "github" "codeberg" "reddit" "discord" "icloud" "hytale" "skrime" ];
  };
}
