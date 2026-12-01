{ config, pkgs, pkgs-unstable, ... }:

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
  ];
  
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.initrd.kernelModules = [ "amdgpu" ];

  services.getty.autologinUser = "cat";
  services.fstrim.enable = true;
  
  networking.hostName = "bed";
  networking.networkmanager.enable = true;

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
    jack.enable = true;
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
  hardware.uinput.enable = true;

  programs.nix-ld.enable = true;

  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-gtk ];
  };

  services.keyd = {
    enable = true;
    keyboards.default = {
      ids = [ "*" ];
      settings.main.capslock = "home";
    };
  };


  users.users.cat = {
    isNormalUser = true;
    extraGroups = [ "networkmanager" "wheel" "video" "input" "uinput" ];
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
    grim
    gpu-screen-recorder
    imv
    mpv
    imagemagick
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