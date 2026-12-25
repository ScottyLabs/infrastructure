{
  cadvisor = 4194;
  # Caddy's default for its admin API and metrics
  caddyAdmin = 2019;
  cliProxyApi = 8317;
  collarBroker = 8094;
  forgejo = {
    http = 3002;
    # Expects a PROXY header on every connection
    ssh = 2222;
    # haproxy port that adds the PROXY header for git on the same host
    sshLocal = 2223;
  };
  garage = {
    s3 = 3900;
    rpc = 3901;
    web = 3902;
    admin = 3903;
  };
  grafana = 3000;
  # Default 5000 is taken by AirPlay Receiver on macOS
  harmonia = 5001;
  headplane = 3100;
  headscale = {
    http = 8085;
    metrics = 9091;
    # Caddy port for connections from the spectrum-proxy Worker
    spectrum = 8444;
  };
  kennel = 3001;
  keycloak = {
    http = 8080;
    management = 9092;
  };
  litellm = 4000;
  loki = {
    http = 3101;
    grpc = 9095;
  };
  mautrix = {
    discord = 29334;
    slack = 29335;
  };
  ncro = 5002;
  nodeExporter = 9100;
  openbao = {
    api = 8200;
    cluster = 8201;
  };
  otelCollector = {
    otlpGrpc = 4317;
    otlpHttp = 4318;
    # The collector's default for its own metrics
    metrics = 8888;
  };
  prometheus = 9090;
  ricochet = 8090;
  runnerCache = 8088;
  snot = 5555;
  synapse = {
    http = 8008;
    metrics = 9008;
  };
  systemdExporter = 9558;
  tempo = {
    http = 3200;
    grpc = 9096;
    otlpGrpc = 4327;
    otlpHttp = 4328;
  };
  uptimeKuma = 3001;
  vaultwarden = 8222;
}
