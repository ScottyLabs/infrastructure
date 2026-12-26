{ config, lib, ... }:
let
  inherit (config.dns) zones;
in
{
  options.dns.zones = lib.mkOption {
    type = lib.types.attrsOf lib.types.str;
    readOnly = true;
    description = "Cloudflare zone IDs keyed by domain";
  };

  config.dns.node =
    { config, ... }:
    {
      options.ZONE = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        description = "Cloudflare zone ID";
      };

      options.APEX = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        readOnly = true;
        default = lib.findFirst (zone: lib.hasSuffix ".${zone}" ".${config.FQDN}") null (
          lib.attrNames zones
        );
        description = "Cloudflare zone containing this name";
      };
    };

  config.dns.zones = lib.listToAttrs (
    map (node: lib.nameValuePair node.FQDN node.ZONE) (
      lib.filter (node: node.ZONE != null) config.dns.nodes
    )
  );

  config.flake.dns = {
    build = {
      occ.ZONE = "5bad63854979cad3d5b8b2a9b97aae67";
      terrier.ZONE = "5ec9401ebede43c78ad0167fefd3b862";
    };
    com = {
      andrew-inbox.ZONE = "388da333f823d55e3d5cfbd686303ed4";
      cmubulletin.ZONE = "4585d8c6e8c50f8e8450c220783d6cc3";
      cmucal.ZONE = "b485862979e222b68b5980cc50e8c63b";
      cmucourses.ZONE = "eacdf87531ae2114049a9585ab73ef9d";
      cmueats.ZONE = "78a8413b3e73553f7def8cefe1bdc386";
      cmugpt.ZONE = "dfe11e930ca4ef3d94cd9f79072315cd";
      cmuhousing.ZONE = "90331dc9edd007e59c828faa3b8d73a9";
      cmuinsta.ZONE = "261d3e0e93bb02ae1e6f31c7b09c6441";
      cmumaps.ZONE = "a0686a6fe9f1e181d0c1dcdf9c293a9b";
      cmustudy.ZONE = "3b8197fed31cd2c5f52b2bbbe8b1fa0f";
      rent-pgh.ZONE = "03d47c74036171bb4a0ad2679adf7ca5";
      scottygo.ZONE = "0dc43b309b5bcfe88dff25b3bc14e0d9";
      tartanhacks.ZONE = "2d4a1424a61322658b5e478b6f563e26";
    };
    courses = {
      cmu.ZONE = "a3c2419a7e47cdc909022c5815310013";
    };
    dev = {
      cmu.ZONE = "9ae67b02fb7f5a546a8fd18527115ea5";
      scottylabs.ZONE = "5c2e7faf46bf72319da6cdffadca7f43";
    };
    do = {
      cmu.ZONE = "acfb686acc0532474d7f379317afb648";
    };
    guide = {
      cmu.ZONE = "98d2138c49ff1067e6fc6146febadcca";
    };
    homes = {
      cmu.ZONE = "c304ee4431d1d2c0313343aff8ffc338";
    };
    live = {
      roomies.ZONE = "706d92947e0941effeffd392637f97a2";
    };
    lol = {
      cmu.ZONE = "dbedf6cff671263c0d6f69b482895ee4";
      scotty.ZONE = "d8546107eab7e3bf8d413759c28b66c2";
    };
    net = {
      scottylabs.ZONE = "55c7eec3f2a44b6b943962682d1d1953";
    };
    org = {
      collegecart.ZONE = "9746fc8415923e40c5961ad58708e7f6";
      doggylabs.ZONE = "c46bbc75077117690939c20f203a3c00";
      scottylabs.ZONE = "ab365d7cec88f972e0b26bf59afd174f";
      tartanhacks.ZONE = "50f297e4046f66a46bcb445f9b92f2c3";
    };
    quest = {
      cmu.ZONE = "2bf8696c7e2fdc56f9b9e98443f001cc";
    };
    shop = {
      cmuservice.ZONE = "6a38c25604c09abe30baff7e2176a673";
    };
    vote = {
      tartan.ZONE = "97416783adc55489c6f601bbfaa48936";
    };
  };
}
