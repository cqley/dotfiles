{ config, lib, pkgs, pkgs-unstable, ... }:

{
  imports = [ 
    ./hardware-configuration.nix
    ./components/wireguard.nix
    ./components/wm.nix
    ../../modules/system/core.nix
    ../../modules/system/names.nix
    ../../modules/system/mesh.nix
    ../../modules/system/editor.nix
    ../../modules/system/files.nix
    ../../modules/system/btop.nix
    ../../modules/system/layout.nix
    ../../modules/system/desktop.nix
    ../../modules/misc/public.nix
    ../../modules/misc/ariang.nix
    ../../modules/misc/espanso.nix
    ../../modules/misc/pass.nix
    ../../modules/misc/mc.nix
  ];
  
  boot.loader.grub = {
    enable = true;
    device = "/dev/nvme0n1";
    useOSProber = true;
  };
  boot.kernelPackages = pkgs.linuxPackages;

  boot.kernelModules = [ "i2c-dev" ];
  hardware.i2c.enable = true;

  services.getty.autologinUser = "cat";
  services.fstrim.enable = true;
  
  networking.hostName = "box";
  networking.networkmanager.enable = true;

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  services.xserver.videoDrivers = [ "nvidia" ];
  hardware.nvidia = {
    modesetting.enable = true;
    powerManagement.enable = false;
    nvidiaSettings = true;
    open = true;
    package = config.boot.kernelPackages.nvidiaPackages.stable;
  };

  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
    jack.enable = true;
  };

  security.wrappers.gsr-kms-server = {
    owner = "root";
    group = "root";
    capabilities = "cap_sys_admin+ep";
    source = "${pkgs.gpu-screen-recorder}/bin/gsr-kms-server";
};

  services.udisks2.enable = true;
  programs.hyprland.enable = true;

  environment.etc."xdg/kitty/kitty.conf".text = lib.mkAfter ''
    cursor_trail 3
    cursor_trail_decay 0.1 0.4
  '';
  programs.dconf.enable = true;
  programs.steam.enable = true;
  programs.steam.extraCompatPackages = with pkgs; [
    proton-ge-bin
  ];

  programs.nix-ld.enable = true;

  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  services.keyd = {
    enable = true;
    keyboards.default = {
      ids = [ "3554:fa09" ];
      settings.main.capslock = "home";
    };
  };

  users.users.cat = {
    isNormalUser = true;
    description = "cat";
    extraGroups = [ "networkmanager" "wheel" "input" ];
    shell = pkgs.fish;
  };

  environment.systemPackages = with pkgs; [
    git
    coreutils
    gawk
    ouch
    dnsutils
    wireguard-tools
    kitty
    tmux
    pkgs-unstable.quickshell
    awww
    wl-clipboard
    libnotify
    brightnessctl
    ddcutil
    grim
    gpu-screen-recorder
    imv
    mpv
    imagemagick
    kdePackages.kdenlive
    wiremix
    zathura
    libreoffice
    claude-code
    sox
    cava
  ];

  fonts.packages = with pkgs; [
    inter
    libertinus
    noto-fonts
    courier-prime
    noto-fonts-cjk-sans
    noto-fonts-color-emoji
    nerd-fonts.jetbrains-mono
  ];

}