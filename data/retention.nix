# Retention periods and log ingestion windows
let
  hours = n: {
    seconds = n * 60 * 60;
    h = "${toString n}h";
  };
  days = n: {
    days = n;
    seconds = n * 24 * 60 * 60;
    h = "${toString (n * 24)}h";
    d = "${toString n}d";
  };
in
{
  # Loki logs; Keycloak audit and admin events
  logs = days 180;
  # Max age of incoming log lines before Loki rejects them
  logIngestion = days 7;
  # Max age of journal entries Alloy reads on startup
  # Must fit within Loki's logIngestion limit
  journalCatchUp = hours 12;
  # Prometheus metric samples
  metrics = days 30;
  # Tempo traces
  traces = days 14;
  # Restic snapshots and pgBackRest full backups
  backups = days 90;
  # Time before restic thins Valkey's 5-minute snapshots to one per day
  valkeySnapshots = days 2;
  # btrbk daily snapshots of /
  snapshots = days 3;
  # Minimum age before btrbk deletes any snapshot
  snapshotsMin = days 2;
  # Local copies of Forgejo dumps after restic uploads them
  forgejoDumps = hours 12;
  # Nix profile generations on every host
  nixStore = days 7;
  # Recent store paths and profile generations in Harmonia's cache on deploy-01
  binaryCache = days 7;
  # Synapse local media since its last access
  matrixMedia = days 1;
}
