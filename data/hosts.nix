{
  scottylabs = {
    infra-01 = {
      domain = "scottylabs.org";
      system = "x86_64-linux";
      ssh = ./host-keys/scottylabs/infra-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/infra-01.age.pub;
      cache = "infra-01.scottylabs.org-1:U3gvVsTwubsVtsd2T1Ph5F+M1PaOz/z74X6Ih4SbrFI=";
    };
    mac-01 = {
      domain = "scottylabs.org";
      system = "aarch64-darwin";
      ssh = ./host-keys/scottylabs/mac-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/mac-01.age.pub;
      cache = "mac-01.scottylabs.org-1:l7EYPN6Peb60pozMrlHUINyTz7mAqtRMtTZfhnQVKJ8=";
    };
    mac-02 = {
      domain = "scottylabs.org";
      system = "aarch64-darwin";
      ssh = ./host-keys/scottylabs/mac-02.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/mac-02.age.pub;
      cache = "mac-02.scottylabs.org-1:k35vESqkaneooJdGQ+Ne0f3/mDZtBr/nxBIuP40594k=";
    };
    ci-01 = {
      domain = "scottylabs.org";
      system = "aarch64-linux";
      ssh = ./host-keys/scottylabs/ci-01.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/ci-01.age.pub;
      cache = "ci-01.scottylabs.org-1:0DT6xnQ3qbzrcFypiQ6COWIAplEvlUnGz+0A/6IMEwk=";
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
      cache = "signage-01.scottylabs.org-1:DgFjQ/nJRMj5Bp0Q6YgIaj81cZ3eIPZ6Us/NNaCIcJs=";
    };
    snoopy = {
      domain = "scottylabs.org";
      system = "x86_64-linux";
      ssh = ./host-keys/scottylabs/snoopy.mldsa44-ed25519.pub;
      age = ./host-keys/scottylabs/snoopy.age.pub;
      cache = "snoopy.scottylabs.org-1:TXprqCrvF2Cr5EK6flZ4+Ttp9fGLsVAjGb0WikyNd88=";
    };
  };
  studentactivities = {
    git-01 = {
      domain = "andrew.cmu.edu";
      system = "x86_64-linux";
      ssh = ./host-keys/studentactivities/git-01.mldsa44-ed25519.pub;
      age = ./host-keys/studentactivities/git-01.age.pub;
      cache = "git-01.andrew.cmu.edu-1:u+gpUZnRZfIB/fJAyjSsNoCaLg6ZqHBnwF6ucVgfuMQ=";
    };
  };
  studentgovernment = {
    elect-01 = {
      domain = "andrew.cmu.edu";
      system = "x86_64-linux";
      ssh = ./host-keys/studentgovernment/elect-01.mldsa44-ed25519.pub;
      age = ./host-keys/studentgovernment/elect-01.age.pub;
      cache = "elect-01.andrew.cmu.edu-1:QaJrfKR7i6GuUWzBR7v/PE/vUceh8iX5r/eqmJYqwh4=";
    };
  };
  thetartan = {
    www-04 = {
      domain = "thetartan.org";
      system = "x86_64-linux";
      ssh = ./host-keys/thetartan/www-04.mldsa44-ed25519.pub;
      age = ./host-keys/thetartan/www-04.age.pub;
      cache = "www-04.thetartan.org-1:xuLa/YjK/B0B4Mji8UNzzs2CHZZlwKS4hOb+qU+cb+c=";
    };
  };
}
