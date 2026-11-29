{
  pkgs,
}:
let
  version = "v1.0.1";
  rev = "20778a6dbb01f13024642851bb592bf67c9fec05";

  source = pkgs.fetchFromGitHub {
    owner = "agent-substrate";
    repo = "substrate";
    inherit rev;
    hash = "sha256-8qZR+bOdCLEMBMFID/XQmZ7LwkyZUlRmHIsdSYd2q6k=";
  };

  # The installer reads its manifests from this checkout. Keep the upstream
  # kind profile, but use the cluster-local registry name this deployment
  # actually creates: `registry` in the ate-system namespace, not kind's
  # `kind-registry`.
  installSource = pkgs.runCommandLocal "agent-substrate-source-${version}" { } ''
    cp -a ${source} $out
    chmod -R u+w $out
    substituteInPlace $out/manifests/ate-install/kind/atelet/kustomization.yaml \
      --replace-fail 'kind-registry:5000' 'registry:5000'
    chmod -R a-w $out
  '';

  # The upstream release stamps these. Match the release binaries so the
  # installer records and the CLI report the version the cluster runs.
  ldflags = [
    "-X=go.ate.dev/substrate/internal/version.Version=${version}"
    "-X=go.ate.dev/substrate/internal/version.Commit=${rev}"
    "-X=go.ate.dev/substrate/internal/version.BuildDate=2026-11-19T16:02:18-08:00"
  ];

  tools = pkgs.buildGoModule {
    pname = "agent-substrate-tools";
    inherit version ldflags;
    src = source;
    # The upstream tree vendors its Go dependencies.
    vendorHash = null;
    subPackages = [
      "cmd/ate-setup"
      "cmd/kubectl-ate"
    ];
    doCheck = false;

    meta = {
      description = "Agent Substrate installer and kubectl-ate plugin";
      homepage = "https://www.ate.dev/";
      license = pkgs.lib.licenses.asl20;
      mainProgram = "kubectl-ate";
      platforms = pkgs.lib.platforms.linux;
    };
  };
in
{
  inherit installSource source tools;

  # Only the CLI belongs in the user profile. The installer runs from the
  # systemd service below, which needs the source checkout as its working
  # directory; a bare ate-setup in $PATH would not find the manifests.
  kubectlAte =
    pkgs.runCommandLocal "kubectl-ate-${version}"
      {
        meta = tools.meta // {
          mainProgram = "kubectl-ate";
        };
      }
      ''
        mkdir -p $out/bin
        ln -s ${tools}/bin/kubectl-ate $out/bin/kubectl-ate
      '';
}
