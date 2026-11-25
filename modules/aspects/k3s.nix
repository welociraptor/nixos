{
  # A single-node k3s server with its embedded sqlite datastore: this host
  # runs a local Kubernetes API to develop against, not an HA control plane.
  # `services.k3s` already puts its own binary (and thus `k3s kubectl`) in
  # environment.systemPackages; kubectl is added separately because the
  # packaged k3s only exposes kubectl as a subcommand.
  flake.modules.nixos.k3s =
    { pkgs, ... }:
    {
      services.k3s = {
        enable = true;
        # k3s writes the admin kubeconfig root-only, 0600. Make it readable to
        # the k3s group instead of putting a copy in the home directory or
        # running every kubectl call through sudo; the file stays tied to the
        # certificates k3s manages.
        extraFlags = [
          "--write-kubeconfig-mode=0640"
          "--write-kubeconfig-group=k3s"
        ];
      };

      users.groups.k3s = { };
      users.users.welociraptor = {
        extraGroups = [ "k3s" ];
        packages = [ pkgs.kubectl ];
      };

      # kubectl reads ~/.kube/config by default, but k3s owns its kubeconfig
      # in /etc, so point kubectl at it rather than duplicating the
      # credentials.
      environment.sessionVariables.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";
    };
}
