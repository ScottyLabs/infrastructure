{
  scottylabs = {
    infra-01 = {
      domain = "scottylabs.org";
      system = "x86_64-linux";
      ssh = ./host-keys/scottylabs/infra-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/infra-01.age.pub;
      cache = "infra-01.scottylabs.org-2:FiULgjbM56V/eQiTN64Tgq8L/K5ZMIuRLm01KgYvlA4=";
    };
    mac-01 = {
      domain = "scottylabs.org";
      system = "aarch64-darwin";
      ssh = ./host-keys/scottylabs/mac-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/mac-01.age.pub;
      cache = "mac-01.scottylabs.org-2:F0vKsmZx6cSWQuTEVzETCE+Dg4/wPf44v7d449oKycg=";
    };
    mac-02 = {
      domain = "scottylabs.org";
      system = "aarch64-darwin";
      ssh = ./host-keys/scottylabs/mac-02.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/mac-02.age.pub;
      cache = "mac-02.scottylabs.org-2:fz/saIPBiovXl5iaFiPKmAMMkRG2K32921C4wUg/JpE=";
    };
    ci-01 = {
      domain = "scottylabs.org";
      system = "aarch64-linux";
      ssh = ./host-keys/scottylabs/ci-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/ci-01.age.pub;
      cache = "ci-01.scottylabs.org-2:SnuaBYoM/7x8lvHBG84v5j4wH5VQrpUzxGnn86oHZOY=";
    };
    deploy-01 = {
      domain = "scottylabs.org";
      system = "x86_64-linux";
      ssh = ./host-keys/scottylabs/deploy-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/deploy-01.age.pub;
      cache = "deploy-01.scottylabs.org-1:TtFRYjsx76lUXkCDvobNkTFZGOeLZFKTzdKX9oyiCcY=";
    };
    signage-01 = {
      domain = "scottylabs.org";
      system = "x86_64-linux";
      ssh = ./host-keys/scottylabs/signage-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/signage-01.age.pub;
      cache = "signage-01.scottylabs.org-2:jOnSR7gcORIOlEvdra3/sjCiUqw3WAgQdMJjiP1oj2I=";
    };
    snoopy = {
      domain = "scottylabs.org";
      system = "x86_64-linux";
      ssh = ./host-keys/scottylabs/snoopy.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/snoopy.age.pub;
      cache = "snoopy.scottylabs.org-2:Jr4mI+VuyUW0Nl3mGb4woGWfprYNq9tAIZHeTAvSqe8=";
    };
  };
  studentactivities = {
    git-01 = {
      domain = "andrew.cmu.edu";
      system = "x86_64-linux";
      ssh = ./host-keys/studentactivities/git-01.mldsa44-ed25519.pub;
      age = ./host-keys/studentactivities/git-01.age.pub;
      cache = "git-01.andrew.cmu.edu-2:1NwOA4MRUedHYPB+QKi1AzjFtqzpAJMuRsEMsKDLgF8=";
    };
  };
  studentgovernment = {
    elect-01 = {
      domain = "andrew.cmu.edu";
      system = "x86_64-linux";
      ssh = ./host-keys/studentgovernment/elect-01.mldsa44-ed25519.pub;
      age = ./host-keys/studentgovernment/elect-01.age.pub;
      cache = "elect-01.andrew.cmu.edu-2:zjkixKVCGZNmCgw/MU+la9R05hHxBYazOT+AzXWcskE=";
    };
  };
  thetartan = {
    www-04 = {
      domain = "thetartan.org";
      system = "x86_64-linux";
      ssh = ./host-keys/thetartan/www-04.mldsa44-ed25519.pub;
      age = ./host-keys/thetartan/www-04.age.pub;
      cache = "www-04.thetartan.org-2:IcjMFITvaHyWRrF3HDfZX/gEvUNVgxJSMNaiDlMS/Tg=";
    };
  };
}
