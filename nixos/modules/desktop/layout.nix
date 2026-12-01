{ lib, ... }:

let
  dirs = {
    DESKTOP = "desktop";
    DOCUMENTS = "documents";
    DOWNLOAD = "downloads";
    MUSIC = "music";
    PICTURES = "pictures";
    PROJECTS = "projects";
    PUBLICSHARE = "public";
    TEMPLATES = "templates";
    VIDEOS = "videos";
  };
in
{
  home.dirs = lib.attrValues dirs;
  home.files.".config/user-dirs.conf".text = "enabled=False";
  home.files.".config/user-dirs.dirs".text = lib.concatStrings
    (lib.mapAttrsToList (k: v: "XDG_${k}_DIR=\"/home/cat/${v}\"\n") dirs);
}
