{ pkgs, inputs, ... }:

let
  version = "0.22.4.1";
  package = inputs.helium.packages.${pkgs.stdenv.hostPlatform.system}.helium.overrideAttrs (old: {
    inherit version;
    src = pkgs.fetchurl {
      url = "https://github.com/imputnet/helium-linux/releases/download/${version}/helium-bin_${version}-1_amd64.deb";
      hash = "sha256-78vTqSQsaXs0t5OWxSKXA407n0L+23kOpLS+n/EbuKk=";
    };
    postFixup = (old.postFixup or "") + ''
      mv $out/bin/helium $out/bin/.helium-lucy
      cat > $out/bin/helium <<EOF
      #!${pkgs.runtimeShell}
      if [ "\$XDG_CURRENT_DESKTOP" = lucy ]; then
        export XDG_SESSION_TYPE=wayland
        set -- --ozone-platform=x11 "\$@"
      fi
      exec $out/bin/.helium-lucy "\$@"
      EOF
      chmod +x $out/bin/helium
    '';
  });
in
{
  imports = [ inputs.helium.nixosModules.default ];

  programs.helium = {
    enable = true;
    inherit package;
  };
}
