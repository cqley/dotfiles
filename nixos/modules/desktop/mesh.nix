{
  networking.firewall.interfaces.wg0.allowedTCPPorts = [ 22 ];

  programs.git.config.url."git@bin:".insteadOf = [ "git@git.1f2t.org:" "ssh://git@git.1f2t.org/" ];
}
