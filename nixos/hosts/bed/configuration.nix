{ config, pkgs, pkgs-unstable, ... }:

{
  imports = [ 
    ./hardware-configuration.nix
    ./components/wireguard.nix
    ./components/wm.nix
    ./components/lucy.nix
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
    ../../modules/desktop/helium.nix
  ];
  
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.initrd.kernelModules = [ "amdgpu" ];

  services.getty.autologinUser = "cat";
  services.fstrim.enable = true;
  
  networking.hostName = "bed";

  hardware.graphics = {
    enable = true;
    enable32Bit = true;
  };

  services.xserver.videoDrivers = [ "amdgpu" ];

  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  security.wrappers.gsr-kms-server = {
    owner = "root";
    group = "root";
    capabilities = "cap_sys_admin+ep";
    source = "${pkgs.gpu-screen-recorder}/bin/gsr-kms-server";
};

  services.udev.extraRules = ''KERNEL=="uinput", MODE="0660", GROUP="uinput", OPTIONS+="static_node=uinput"'';
  services.tlp.enable = true;
  services.udisks2.enable = true;
  services.upower.enable = true;
  programs.hyprland.enable = true;
  programs.dconf.enable = true;
  programs.steam.enable = true;
  programs.steam.extraCompatPackages = with pkgs; [
    proton-ge-bin
  ];
  hardware.uinput.enable = true;

  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  services.keyd = {
    enable = true;
    keyboards.default = {
      ids = [ "*" ];
      settings.main = {
        capslock = "home";
        rightcontrol = "rightcontrol";
        rightshift = "rightshift";
      };
    };
  };


  users.users.cat.extraGroups = [ "video" "input" "uinput" ];

  environment.sessionVariables.STEAM_FORCE_DESKTOPUI_SCALING = "1.6";

  environment.systemPackages = with pkgs; [
    awww
    brightnessctl
    cava
    coreutils
    gawk
    gpu-screen-recorder
    grim
    imagemagick
    imv
    libnotify
    libreoffice
    mpv
    pipewire.jack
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