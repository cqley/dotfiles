{ config, lib, pkgs, pkgs-unstable, ... }:

{
  imports = [ ./home.nix ./shell.nix ./ssh.nix ];

  users.users.cat = {
    isNormalUser = true;
    description = "cat";
    extraGroups = [ "networkmanager" "wheel" ];
    shell = pkgs.fish;
  };

  networking.networkmanager.enable = true;
  programs.nix-ld.enable = true;
  programs.git.enable = true;

  environment.systemPackages = with pkgs; [
    claude-code
    pkgs-unstable.codex
    dnsutils
    ouch
    sox
    tmux
    wireguard-tools
  ];

  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.optimise.automatic = true;
  nix.settings.allowed-users = [ "@wheel" ];
  nix.daemonCPUSchedPolicy = "idle";
  nix.daemonIOSchedClass = "idle";

  nix.gc = {
    automatic = true;
    dates = "daily";
    options = "--delete-older-than 3d";
  };

  boot.blacklistedKernelModules = [ "esp4" "esp6" "rxrpc" ];
  boot.extraModprobeConfig = ''
    install esp4 ${pkgs.coreutils}/bin/false
    install esp6 ${pkgs.coreutils}/bin/false
    install rxrpc ${pkgs.coreutils}/bin/false
  '';

  system.preSwitchChecks.host = ''
    read -r host < /proc/sys/kernel/hostname
    case $host in
      ${lib.concatStringsSep "|" (lib.remove config.networking.hostName [ "box" "bed" "bin" ])})
        echo "this is $host, not ${config.networking.hostName}. run rebuild"
        exit 1
        ;;
    esac
  '';

  zramSwap = {
    enable = true;
    memoryPercent = 25;
  };

  time.timeZone = "Europe/Berlin";
  i18n.defaultLocale = "en_US.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "de_DE.UTF-8";
    LC_IDENTIFICATION = "de_DE.UTF-8";
    LC_MEASUREMENT = "de_DE.UTF-8";
    LC_MONETARY = "de_DE.UTF-8";
    LC_NAME = "de_DE.UTF-8";
    LC_NUMERIC = "de_DE.UTF-8";
    LC_PAPER = "de_DE.UTF-8";
    LC_TELEPHONE = "de_DE.UTF-8";
    LC_TIME = "de_DE.UTF-8";
  };

  security.doas.enable = true;
  security.sudo.enable = false;
  security.doas.extraRules = [{
    users = [ "cat" ];
    keepEnv = true;
    persist = true;
  }];

  nixpkgs.config.allowUnfree = true;

  documentation.enable = false;
  documentation.man.enable = false;

  system.stateVersion = "26.05";
}
