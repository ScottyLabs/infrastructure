{ config, ... }:
{
  # Computer Club VM (g:scottylabs:snoopy)
  flake.dns.org.scottylabs.snoopy = {
    SYSTEM = {
      platform = "x86_64-linux";
      organization = "scottylabs";
    };
    A = "128.237.157.156";
    CACHE = "snoopy.scottylabs.org-2:Jr4mI+VuyUW0Nl3mGb4woGWfprYNq9tAIZHeTAvSqe8=";
  };

  flake.modules.nixos.scottylabs-snoopy = {
    imports = [ config.flake.modules.nixos.computer-club ];

    system.stateVersion = "25.11";
  };
}
