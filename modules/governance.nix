{
  perSystem =
    { helpers, ... }:
    let
      governance = helpers.buildRustService {
        src = ../.;
        paths = [ "crates" ];
        pname = "governance";
        version = "0.1.0";
        buildArgs.cargoExtraArgs = "--locked -p governance";
      };
    in
    {
      scottylabs.rust.enable = true;

      packages = { inherit governance; };
      tools.governance.package = governance;
    };
}
