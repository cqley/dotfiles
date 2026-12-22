{ config, lib, pkgs, inputs, ... }:

let
  version = "0.23.3.1";
  package = inputs.helium.packages.${pkgs.stdenv.hostPlatform.system}.helium.overrideAttrs (old: {
    inherit version;
    src = pkgs.fetchurl {
      url = "https://github.com/imputnet/helium-linux/releases/download/${version}/helium-bin_${version}-1_amd64.deb";
      hash = "sha256-Mz3ntQSCLA7X5umDcWdw0e6mgSIarz8VTS5tJjWZX8o=";
    };
    postFixup = (old.postFixup or "") + ''
      mv $out/bin/helium $out/bin/.helium-lucy
      conf=$(sed -n "s/^export FONTCONFIG_FILE='\(.*\)'$/\1/p" $out/bin/.helium-lucy)
      test -f "$conf"
      mkdir -p $out/share
      cat > $out/share/fonts.conf <<EOF
      <?xml version="1.0"?>
      <!DOCTYPE fontconfig SYSTEM "urn:fontconfig:fonts.dtd">
      <fontconfig>
        <include>$conf</include>
        <selectfont>
          <rejectfont>
            <pattern><patelt name="family"><string>deserted</string></patelt></pattern>
          </rejectfont>
        </selectfont>
      </fontconfig>
      EOF
      substituteInPlace $out/bin/.helium-lucy --replace-fail "$conf" "$out/share/fonts.conf"
      cat > $out/bin/helium <<EOF
      #!${pkgs.runtimeShell}
      if [ "\$XDG_CURRENT_DESKTOP" = lucy ]; then
        export XDG_SESSION_TYPE=wayland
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
    flags = [
      "--load-extension=${./helium}"
      "--force-dark-mode"
    ];
    policies = {
      "3rdparty".extensions.blockjmkbacgjkknlgpkjjiijinjdanf.toOverwrite.filterLists = [
        "adguard-cookies"
        "adguard-generic"
        "adguard-mobile-app-banners"
        "adguard-other-annoyances"
        "adguard-popup-overlays"
        "adguard-social"
        "adguard-spyware-url"
        "adguard-widgets"
        "easylist"
        "easylist-annoyances"
        "easylist-chat"
        "easylist-newsletters"
        "easylist-notifications"
        "easyprivacy"
        "fanboy-ai-suggestions"
        "fanboy-cookiemonster"
        "fanboy-social"
        "fanboy-thirdparty_social"
        "helium-annoyances"
        "helium-unbreak"
        "plowe-0"
        "ublock-annoyances"
        "ublock-badware"
        "ublock-cookies-adguard"
        "ublock-cookies-easylist"
        "ublock-experimental"
        "ublock-filters"
        "ublock-privacy"
        "ublock-quick-fixes"
        "ublock-unbreak"
        "urlhaus-1"
        "user-filters"
      ];
      AutoLaunchProtocolsFromOrigins = [{
        protocol = "mpv";
        allowed_origins = [ "https://watch.bin" "http://10.0.0.1:8098" ];
      }];
      AutofillAddressEnabled = false;
      AutofillCreditCardEnabled = false;
      DefaultSearchProviderEnabled = true;
      DefaultSearchProviderName = "duckduckgo";
      DefaultSearchProviderSearchURL = "https://duckduckgo.com/?q={searchTerms}";
      DefaultSearchProviderSuggestURL = "https://duckduckgo.com/ac/?q={searchTerms}&type=list";
      ExtensionInstallForcelist = map (id: "${id};https://clients2.google.com/service/update2/crx?prodversion=999") [
        "cbghhgpcnddeihccjmnadmkaejncjndb"
        "mnjggcdmjocbbbhaepdhchncahnbgone"
        "nngceckbapebfimnlniiiahkandclblb"
      ];
      ManagedBookmarks = [
        { toplevel_name = "sites"; }
        {
          name = "1f2t";
          children = map (name: { inherit name; url = "https://${if name == "1f2t" then "" else "${name}."}1f2t.org"; }) [
            "1f2t"
            "blog"
            "git"
            "music"
            "share"
            "stream"
          ];
        }
        {
          name = "bin";
          children = lib.mapAttrsToList (name: _: { inherit name; url = "https://${name}.bin"; }) config.names.sites;
        }
      ];
      PasswordManagerEnabled = false;
    };
  };
}
