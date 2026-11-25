{
  # RustFS is the host's S3-compatible object store. It exists for the
  # omnigraph cluster in `omnigraph-cluster.nix`, whose server boots from an
  # `s3://` root: omnigraph's graph commit protocol needs conditional writes
  # (`If-None-Match`/`If-Match` on PUT), which RustFS implements and which
  # Omnigraph's own S3 test suite runs against.
  #
  # It listens on loopback only. The host runs no firewall, so a wildcard bind
  # would publish the store to the network; every client (the omnigraph server
  # and the CLI) runs on this machine.
  #
  # Credentials live outside the Nix store in /etc/omnigraph/s3.env, shared with
  # omnigraph-server so both halves present one identity. Create it once as
  # 0440 root:welociraptor (readable by the operator, who needs the same keys
  # for direct cluster commands), with one random pair written under both names:
  #
  #   RUSTFS_ACCESS_KEY=...        RUSTFS_SECRET_KEY=...        # rustfs
  #   AWS_ACCESS_KEY_ID=...        AWS_SECRET_ACCESS_KEY=...     # omnigraph
  #
  # `openssl rand -hex 24` is enough for each value.
  #
  # The bucket is not created here: creating it is one object-store write that
  # then outlives every rebuild, and doing it would cost a permanent client
  # dependency. Create it once (`nix shell nixpkgs#awscli2 -c aws --endpoint-url
  # http://127.0.0.1:9000 s3api create-bucket --bucket omnigraph`, with the
  # credentials exported) and again only if /var/lib/rustfs is lost.
  flake.modules.nixos.rustfs =
    { ... }:
    {
      services.rustfs = {
        enable = true;
        environmentFile = "/etc/omnigraph/s3.env";
        settings = {
          RUSTFS_VOLUMES = "/var/lib/rustfs";
          RUSTFS_ADDRESS = "127.0.0.1:9000";
          # SigV4 signs the region; it has to match the clients' AWS_REGION.
          RUSTFS_REGION = "us-east-1";
          # Nothing browses the store: omnigraph is its only client.
          RUSTFS_CONSOLE_ENABLE = "false";
        };
      };
    };
}
