{
  # omnigraph serves clusters only, and this aspect is how the host serves the
  # loa cluster: omnigraph-server boots straight from the `s3://` root in the
  # local RustFS, so the applied ledger there is the whole deployment artifact
  # and no source checkout has to sit on disk.
  #
  # Deployment has to go through the stop/apply/start path below. A running
  # server owns the cluster admission lock, and a served target cannot accept a
  # deployment from an `--unauthenticated` server because the route needs an
  # authenticated actor; bearer tokens plus an applied Cedar policy would buy
  # live deploys at the cost of putting credentials in front of a loopback
  # mirror.
  #
  #   sudo systemctl stop omnigraph-server
  #   set -a; . /etc/omnigraph/s3.env; set +a
  #   export AWS_REGION=us-east-1 AWS_ENDPOINT_URL_S3=http://127.0.0.1:9000
  #   export AWS_S3_FORCE_PATH_STYLE=true AWS_ALLOW_HTTP=true
  #   omnigraph cluster plan  --target s3://omnigraph/loa --config ~/Repositories/loa
  #   omnigraph cluster apply --target s3://omnigraph/loa --config ~/Repositories/loa
  #   sudo systemctl start omnigraph-server
  #
  # Data writes do not need that path: the server performs them, so `load` and
  # `mutate` go to the server target and the objects land in RustFS.
  #
  # The host imports this aspect together with `omnigraph` (the server binary)
  # and `rustfs` (the store it boots from).
  flake.modules.nixos.omnigraph-cluster =
    { pkgs, ... }:
    let
      omnigraph = pkgs.callPackage ./omnigraph/_package.nix { };
    in
    {
      systemd.services.omnigraph-server = {
        description = "Omnigraph cluster server (loa)";
        wantedBy = [ "multi-user.target" ];
        wants = [ "rustfs.service" ];
        after = [ "rustfs.service" ];

        environment = {
          AWS_REGION = "us-east-1";
          AWS_ENDPOINT_URL_S3 = "http://127.0.0.1:9000";
          AWS_S3_FORCE_PATH_STYLE = "true";
          # Plaintext to the store on this machine; no byte crosses a network.
          AWS_ALLOW_HTTP = "true";
        };

        serviceConfig = {
          EnvironmentFile = "/etc/omnigraph/s3.env";
          ExecStart = "${omnigraph}/bin/omnigraph-server --cluster s3://omnigraph/loa --bind 127.0.0.1:8080 --unauthenticated";
          # The server releases the cluster lock on a clean shutdown, so let it
          # drain past the 25 second request grace before SIGKILL.
          TimeoutStopSec = 60;
          Restart = "on-failure";
          RestartSec = 10;

          DynamicUser = true;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          PrivateTmp = true;
          PrivateDevices = true;
          ProtectClock = true;
          ProtectKernelTunables = true;
          ProtectKernelModules = true;
          ProtectControlGroups = true;
          RestrictSUIDSGID = true;
          RestrictRealtime = true;
          LockPersonality = true;
          RestrictAddressFamilies = [
            "AF_INET"
            "AF_INET6"
            "AF_UNIX"
          ];
        };
      };
    };
}
