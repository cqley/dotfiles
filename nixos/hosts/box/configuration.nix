{ config, lib, pkgs, pkgs-unstable, ... }:

{
  imports = [ 
    ./hardware-configuration.nix
    ./components/wireguard.nix
    ./components/wm.nix
    ./components/retro.nix
    ../../modules/common/core.nix
    ../../modules/common/names.nix
    ../../modules/desktop/mesh.nix
    ../../modules/common/editor.nix
    ../../modules/common/files.nix
    ../../modules/common/btop.nix
    ../../modules/desktop/layout.nix
    ../../modules/desktop/desktop.nix
    ../../modules/common/public.nix
    ../../modules/desktop/ariang.nix
    ../../modules/desktop/espanso.nix
    ../../modules/desktop/mc.nix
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

  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  services.keyd = {
    enable = true;
    keyboards.default = {
      ids = [ "3554:fa09" ];
      settings.main = {
        capslock = "home";
        rightcontrol = "rightcontrol";
        rightshift = "rightshift";
      };
    };
  };

  users.users.cat.extraGroups = [ "input" ];

  environment.systemPackages = with pkgs; [
    awww
    brightnessctl
    cava
    coreutils
    ddcutil
    gawk
    gpu-screen-recorder
    grim
    imagemagick
    imv
    kdePackages.kdenlive
    libnotify
    libreoffice
    mpv
    pkgs-unstable.quickshell
    wiremix
    wl-clipboard
    zathura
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