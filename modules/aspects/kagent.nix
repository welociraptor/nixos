{
  # kagent 1.0, the Kubernetes-native AI agent framework. Every agent runs as
  # an Actor on Agent Substrate, so a kagent installation deploys three things
  # into the on-demand cluster: the kagent control plane (`kagent` namespace),
  # Agent Substrate (`ate-system`, `podcertificate-controller-system`), and a
  # development PostgreSQL that both share. `kagent install` orders all of it
  # and generates the Substrate signing pools and database logins on first run.
  #
  # This replaces the earlier hand-rolled Agent Substrate aspect: kagent 1.0
  # pins its own Substrate charts, and its installer refuses resources that a
  # kustomize install created outside Helm. There is no in-place upgrade from
  # that layout, so the cluster was reinstalled rather than migrated.
  flake.modules.nixos.kagent =
    { pkgs, ... }:
    let
      kagent = pkgs.callPackage ./kagent/_package.nix { };

      # Model provider values. ZenMux serves an OpenAI-compatible Chat
      # Completions API, while the installer defaults its OpenAI provider to
      # the Responses API (used by the Codex harness) with OpenAI's model
      # names. Helm applies `install.kagent.valuesFiles` after the installer's
      # own inline values, so these win.
      #
      # Change the provider here for a different endpoint: keep `provider:
      # OpenAI` for any OpenAI-compatible gateway and adjust `model` to one of
      # that gateway's IDs. The API key itself never lands in the store; see
      # the EnvironmentFile below.
      modelValues = pkgs.writeText "kagent-values.yaml" ''
        providers:
          openAI:
            model: openai/gpt-5-mini
            config:
              baseUrl: https://zenmux.ai/api/v1
              apiFormat: chatCompletions
      '';

      # `kagent install` only accepts chart overrides through this file, not
      # through flags of its own.
      cliConfig = pkgs.writeText "kagent-config.yaml" ''
        install:
          kagent:
            valuesFiles: [${modelValues}]
      '';

      waitForK3s = pkgs.writeShellScript "kagent-wait-for-k3s" ''
        set -eu
        for _ in $(seq 1 150); do
          if ${pkgs.kubectl}/bin/kubectl get --raw=/readyz >/dev/null 2>&1; then
            exit 0
          fi
          sleep 2
        done
        echo "timed out waiting for the k3s API server" >&2
        exit 1
      '';

      install = pkgs.writeShellScript "kagent-install" ''
        set -eu
        # The Helm releases live in k3s' datastore, so they survive cluster
        # restarts. Only install when the release is missing: that keeps an
        # ordinary start offline and fast, and leaves upgrades to an explicit
        # `kagent install` (see below) instead of silently re-rendering on
        # every boot.
        if ${pkgs.kubernetes-helm}/bin/helm status kagent --namespace kagent >/dev/null 2>&1; then
          exit 0
        fi
        if [ -z "''${OPENAI_API_KEY:-}" ]; then
          cat >&2 <<'EOF'
        OPENAI_API_KEY is not set. Create the model provider environment file
        first (the service reads it as welociraptor):

          mkdir -p ~/.config/kagent
          printf 'OPENAI_API_KEY=%s\n' 'sk-...' > ~/.config/kagent/model-provider.env
          chmod 600 ~/.config/kagent/model-provider.env
          sudo systemctl restart kagent.service

        EOF
          exit 1
        fi
        exec ${kagent}/bin/kagent install --config /etc/kagent/config.yaml --namespace kagent
      '';
    in
    {
      users.users.welociraptor.packages = [
        kagent
        pkgs.kubernetes-helm
      ];

      # The model provider key is a secret, so it stays out of the store and
      # out of /etc. `/etc/kagent/` is world-readable but holds only the
      # non-secret chart values and installer config.
      environment.etc."kagent/values.yaml".source = modelValues;
      environment.etc."kagent/config.yaml".source = cliConfig;

      # k3s is on demand, so both units are wanted by k3s rather than by
      # multi-user.target: starting the cluster brings kagent up, and a
      # machine that never starts the cluster runs neither. They run as the
      # developer because kubectl reads the k3s admin kubeconfig through the
      # k3s group, exactly like the session's own kubectl calls.
      systemd.services.kagent = {
        description = "kagent installer";
        wantedBy = [ "k3s.service" ];
        requires = [ "k3s.service" ];
        after = [ "k3s.service" ];
        partOf = [ "k3s.service" ];
        path = [
          pkgs.coreutils
          kagent
          pkgs.kubectl
          pkgs.kubernetes-helm
        ];
        environment = {
          KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";
          HOME = "/home/welociraptor";
        };
        serviceConfig = {
          Type = "oneshot";
          RemainAfterExit = true;
          User = "welociraptor";
          Group = "users";
          SupplementaryGroups = [ "k3s" ];
          EnvironmentFile = "-/home/welociraptor/.config/kagent/model-provider.env";
          ExecStartPre = waitForK3s;
          ExecStart = install;
          TimeoutStartSec = "20min";
          NoNewPrivileges = true;
          PrivateTmp = true;
        };
      };

      # The UI needs its own port-forward, and a stopped cluster has no
      # service to forward to, so restart until kagent is up. Browsing to
      # http://localhost:8082 then shows agents, sessions and the chat UI.
      systemd.services.kagent-ui-tunnel = {
        description = "Loopback tunnel to the kagent UI";
        wantedBy = [ "k3s.service" ];
        requires = [ "k3s.service" ];
        after = [
          "k3s.service"
          "kagent.service"
        ];
        partOf = [ "k3s.service" ];
        startLimitIntervalSec = 0;
        environment = {
          KUBECONFIG = "/etc/rancher/k3s/k3s.yaml";
          HOME = "/home/welociraptor";
        };
        serviceConfig = {
          Type = "simple";
          User = "welociraptor";
          Group = "users";
          SupplementaryGroups = [ "k3s" ];
          ExecStart = "${pkgs.kubectl}/bin/kubectl -n kagent port-forward --address 127.0.0.1 svc/kagent-ui 8082:8080";
          Restart = "always";
          RestartSec = 2;
          NoNewPrivileges = true;
          PrivateTmp = true;
        };
      };
    };
}
