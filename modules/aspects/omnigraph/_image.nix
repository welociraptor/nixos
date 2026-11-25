# The Omnigraph package is a release binary, so the image is a thin wrapper
# around it rather than a second build. k3s imports the tarball from
# `services.k3s.images`, which is why nothing here pushes to a registry.
{
  pkgs,
  omnigraph,
}:
pkgs.dockerTools.buildLayeredImage {
  name = "omnigraph-server";
  tag = omnigraph.version;

  contents = pkgs.buildEnv {
    name = "omnigraph-server-root";
    paths = [
      omnigraph
      pkgs.cacert
    ];
    pathsToLink = [
      "/bin"
      "/etc/ssl"
    ];
  };

  config = {
    Entrypoint = [ "/bin/omnigraph-server" ];
    Env = [
      "HOME=/tmp"
      "SSL_CERT_FILE=/etc/ssl/certs/ca-bundle.crt"
    ];
    ExposedPorts."8080/tcp" = { };
  };
}
