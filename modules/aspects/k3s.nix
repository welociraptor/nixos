{
  # A single-node k3s server with its embedded sqlite datastore: this host
  # runs a local Kubernetes API to develop against, not an HA control plane.
  # `services.k3s` already puts its own binary (and thus `k3s kubectl`) in
  # environment.systemPackages; kubectl is added separately because the
  # packaged k3s only exposes kubectl as a subcommand.
  flake.modules.nixos.k3s =
    { pkgs, ... }:
    let
      # The Freelens AppImage runs inside appimageTools' bubblewrap sandbox,
      # which builds /etc from a fixed allowlist (passwd, ssl, fonts, ...).
      # /etc/rancher is not on that list, so the admin kubeconfig is invisible
      # to the app even though KUBECONFIG points at it. Bind the k3s directory
      # through so the config, and the certificates it references, stay the
      # live files k3s manages rather than a stale copy.
      freelens = pkgs.freelens-bin.overrideAttrs (prev: {
        extraBwrapArgs = (prev.extraBwrapArgs or [ ]) ++ [
          "--ro-bind-try /etc/rancher/k3s /etc/rancher/k3s"
        ];
      });
    in
    {
      services.k3s = {
        enable = true;
        # Agent Substrate targets Kubernetes 1.37+. nixpkgs' default k3s still
        # tracks 1.36, so pin the packaged 1.37 build for this development
        # cluster.
        package = pkgs.k3s_1_37;
        # k3s writes the admin kubeconfig root-only, 0600. Make it readable to
        # the k3s group instead of putting a copy in the home directory or
        # running every kubectl call through sudo; the file stays tied to the
        # certificates k3s manages.
        extraFlags = [
          "--write-kubeconfig-mode=0640"
          "--write-kubeconfig-group=k3s"
          # Agent Substrate's podcertificate-controller and its kubelet
          # projections need these Beta APIs, which k3s leaves disabled
          # because the upstream gates default to false.
          "--kube-apiserver-arg=feature-gates=PodCertificateRequest=true,ClusterTrustBundle=true,ClusterTrustBundleProjection=true"
          # Beta API versions are disabled in DefaultAPIResourceConfigSource even
          # when their feature gate is on, so the version needs enabling too.
          "--kube-apiserver-arg=runtime-config=certificates.k8s.io/v1beta1=true"
          # k3s 1.37 ships a gateway-api-crd addon, but the packaged build does
          # not include its static chart, so the addon's install job retries a
          # 404 forever. Nothing here uses Gateway API, and its CRDs were
          # installed by hand before, so turn the addon off.
          "--disable=gateway-api-crd"
          "--kubelet-arg=feature-gates=PodCertificateRequest=true,ClusterTrustBundle=true,ClusterTrustBundleProjection=true"
        ];
      };

      users.groups.k3s = { };
      users.users.welociraptor = {
        extraGroups = [ "k3s" ];
        packages = [
          pkgs.kubectl
          freelens
        ];
      };

      # gVisor workers put each actor behind a link-local veth. Kind's setup
      # enables proxy ARP/NDP on the node for this, and Agent Substrate's
      # self-managed instructions list the same settings as a node requirement.
      # Raise the neighbor table too: it is global across network namespaces, so
      # its 1024 entry default starts overflowing at around a thousand sandboxes.
      boot.kernel.sysctl = {
        "net.ipv4.conf.all.proxy_arp" = 1;
        "net.ipv6.conf.all.proxy_ndp" = 1;
        "net.ipv4.neigh.default.gc_thresh1" = 4096;
        "net.ipv4.neigh.default.gc_thresh2" = 16384;
        "net.ipv4.neigh.default.gc_thresh3" = 32768;
      };

      # kubectl reads ~/.kube/config by default, but k3s owns its kubeconfig
      # in /etc, so point kubectl at it rather than duplicating the
      # credentials.
      environment.sessionVariables.KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";

      # Freelens does not read KUBECONFIG when building its cluster list: it
      # watches ~/.kube (and its own kubeconfigs directory) instead. Give it a
      # symlink to the k3s kubeconfig there; the sandbox bind above makes the
      # target readable inside the app.
      systemd.tmpfiles.rules = [
        "d /home/welociraptor/.kube 0755 welociraptor users - -"
        "L+ /home/welociraptor/.kube/config - welociraptor users - /etc/rancher/k3s/k3s.yaml"
      ];
    };
}
