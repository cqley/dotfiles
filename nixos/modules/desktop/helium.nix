{ config, lib, pkgs, inputs, ... }:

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
        "ublock-filters"
        "ublock-privacy"
        "ublock-quick-fixes"
        "ublock-unbreak"
        "urlhaus-1"
        "user-filters"
      ];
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
