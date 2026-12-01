{ config, ... }:

let
  host = config.networking.hostName;
  sign = { box = "%"; bed = "$"; bin = "#"; }.${host};
in
{
  programs.fish = {
    enable = true;
    shellAbbrs = {
      rebuild = "doas nixos-rebuild switch --flake /etc/nixos/#${host}";
      update = "doas nix flake update --flake /etc/nixos/ && doas nixos-rebuild switch --flake /etc/nixos/#${host}";
      system = "doas vim /etc/nixos";
    };
    promptInit = ''
      function fish_greeting
      end

      function fish_prompt
          echo -n (prompt_pwd)
          echo -n ' ${sign} '
      end
    '';
  };
}
