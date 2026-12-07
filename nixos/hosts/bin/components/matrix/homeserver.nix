{ ... }:

{
  services.matrix-tuwunel = {
    enable = true;
    stateDirectory = "matrix";

    settings.global = {
      server_name = "1f2t.org";
      allow_registration = true;
      registration_token_file = "/run/credentials/tuwunel.service/registration";
      allow_federation = true;
      allow_encryption = true;

      turn_uris = [
        "turn:1f2t.org:3478?transport=udp"
        "turn:1f2t.org:3478?transport=tcp"
        "turns:1f2t.org:5349?transport=tcp"
      ];
      turn_secret_file = "/run/credentials/tuwunel.service/turn";
      turn_ttl = 86400;

      well_known = {
        client = "https://1f2t.org";
        server = "1f2t.org:443";
        livekit_url = "https://livekit.1f2t.org";
      };
    };
  };
}
