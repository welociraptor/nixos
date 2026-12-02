# Security hardening plan

- **Status:** proposed
- **Date:** 2026-11-28
- **Baseline:** `main` @ `6f84b44`
- **Scope:** `laptop-31` and `desktop-74` (`modules/hosts/*`, `modules/aspects/*`)
- **Out of scope:** application-level security (Bitwarden, browser extensions), network
  perimeter devices, and any machine not described by this flake.

This plan is ordered by impact, not by implementation effort. Each phase is meant to
land and be verified independently. Phase 1 needs no reboot; Phases 2 and 3 do; Phase 3
is the only phase that can destroy data and must run in a maintenance window with a
backup.

---

## 1. Executive summary

### The largest gaps

1. **No full-disk encryption.** Both hosts run an unencrypted `ext4` root and
   `/boot` on a plain vfat ESP. `laptop-31` and `desktop-74` also have unencrypted
   swap; on `desktop-74` the swap partition is auto-activated by
   `systemd-gpt-auto-generator` even though `_desktop-74/hardware.nix` declares
   `swapDevices = [ ]`.
2. **Secure Boot is disabled** while TPM2 is available. Nothing verifies the
   bootloader, kernel, or initrd.
3. **Secrets are in the world-readable Nix store.** The omnigraph Deployment in
   `modules/aspects/omnigraph-cluster.nix` hardcodes the RustFS credential pair as
   plain environment variables, and the manifests themselves are store paths.
4. **Admin cluster credentials are group-readable.** `k3s` writes
   `/etc/rancher/k3s/k3s.yaml` mode 0640 to group `k3s`, and
   `welociraptor` is a member. Kubernetes admin access is host-root-equivalent
   (privileged pods, `hostPath`, `hostNetwork`), which collapses the local
   privilege boundary.
5. **No kernel/userspace hardening baseline.** AppArmor is disabled
   (`/sys/module/apparmor/parameters/enabled` = `N`), and there is no
   `hardening.nix` aspect for sysctls, module blacklisting, or kernel parameters.
6. **Patching depends on a human.** The flake pins `nixos-unstable` but nothing
   advances the lock or rebuilds automatically. `pkgvuln` finds CVEs, but a
   findings exit status is treated as success, so nothing actively surfaces them
   outside the Noctalia widget.
7. **k3s runs continuously for development.** The `laptop-31` control plane,
   beta feature gates, `hostNetwork` overlays, and admin kubeconfig are always on,
   even when no cluster work is happening.

### What is already good

- No SSH daemon; the NixOS firewall is enabled and `desktop-74` has no TCP
  listeners.
- YubiKey PAM for `sudo` and `login`, with a deliberate `sufficient` fallback so
  a lost key cannot lock the account.
- GC retention and `systemd-boot` entry limits are bounded, so old vulnerable
  closures do not accumulate indefinitely.
- `pkgvuln`'s whitelist is genuinely triaged per package version.
- The omnigraph workload already drops all capabilities, uses
  `readOnlyRootFilesystem`, `runAsNonRoot`, and disables service-account token
  automounting.
- `/boot` is mounted with `fmask=0077,dmask=0077`.

### Risk register

| ID  | Risk                                                        | Host(s)          | Priority | Reboot | Reversible |
| --- | ----------------------------------------------------------- | ---------------- | -------- | ------ | ---------- |
| R1  | Unencrypted root and swap; keys survive power loss          | both             | Critical | yes    | data-safe  |
| R2  | Secure Boot and measured boot disabled                      | both             | High     | yes    | yes        |
| R3  | Plaintext RustFS/S3 credentials in Nix store/manifests      | laptop-31        | High     | no     | yes        |
| R4  | `k3s` group ≈ root through admin kubeconfig                 | laptop-31        | High     | no     | yes        |
| R5  | Unauthenticated omnigraph API reachable on host loopback    | laptop-31        | High     | no     | yes        |
| R6  | No sysctl/AppArmor/module hardening baseline                | both             | Medium   | yes    | yes        |
| R8  | k3s and beta feature gates always running                   | laptop-31        | Medium   | no     | yes        |
| R9  | Firefox stores passwords/autofill and allows site prompts   | both             | Low      | no     | yes        |
| R10 | Wi-Fi MAC is stable and Bluetooth powers on at boot         | both             | Low      | reb        | yes        |
| R11 | Unused flake input increases supply-chain surface           | both             | Low      | no     | yes        |

R7 (stale pin, no automatic rebuild or alerting) is addressed by the CI lock
bump in `.github/workflows/update-flake-lock.yml` and `system.autoUpgrade` in
`modules/aspects/nix.nix`; see 5.1.

R12 (the obsolete Pi Node overlay) was resolved before this plan was committed;
see 1.9.

---

## 2. Evidence snapshot

Recorded on `desktop-74` at the baseline commit. `laptop-31` was inspected statically
and shares the `boot`, `network`, `security`, and `hardware-support` aspects.

| Check                                      | Observed value / evidence                                              |
| ------------------------------------------ | ---------------------------------------------------------------------- |
| Root filesystem                            | `ext4`, `nvme0n1p1`, no LUKS/dm-crypt layer                            |
| Swap                                       | 7.5 GiB active, unencrypted; activated from `/dev/disk/by-designator/swap` |
| `/boot`                                    | vfat ESP, `fmask=0077,dmask=0077`                                      |
| Secure Boot                                | `disabled (unknown)`; firmware UEFI 2.70                               |
| TPM2                                       | supported; measured UKI: no                                            |
| AppArmor                                   | module parameter `N`                                                   |
| Active LSMs                                | `landlock,yama,bpf` (no `apparmor`, no `lockdown`)                     |
| Firewall                                   | `firewall.service` active                                              |
| Listening TCP sockets (desktop)            | none                                                                   |
| SSH                                        | not enabled in any aspect                                              |
| Nix trusted/allowed users                  | NixOS defaults: `trusted-users = [ "root" ]`, `allowed-users = [ "*" ]` |
| k3s kubeconfig                             | `--write-kubeconfig-mode=0640 --write-kubeconfig-group=k3s`            |
| RustFS/S3 credential                       | literal `rustfsadmin` pair in `omnigraph-cluster.nix` env arrays       |
| omnigraph server                           | `--unauthenticated`, `hostNetwork`, bound `127.0.0.1:8080`             |
| Browser extensions                         | installed from mutable AMO `latest.xpi` URLs                           |
| Flake inputs                               | `hyprfm` declared in `flake.nix` but unused after `dd7df0c`            |

Useful commands for re-validating the snapshot are in section 9.

---

## 3. Design rules for this plan

- Keep the dendritic layout: put cross-host policy in a new
  `modules/aspects/hardening.nix`; put host-specific boot/disk changes in the
  host module or `hosts/_<host>/` where the generated scan allows it.
- Do not edit `modules/hosts/_*/hardware.nix` for manual settings; the header
  explicitly says the next regeneration will drop them. Put disk/LUKS settings
  in the host module or an aspect.
- Land one risk per rebuild where practical, and take a new generation before
  every boot-critical change.
- Never combine a bootloader change with a LUKS migration in the same
  generation. Keep the old generation and a recovery USB available.
- Keep the passphrase/factor that already works until the new unlock path has
  been reboot-tested at least twice.
- Do not adopt `security.lockKernelModules` until the hotplug matrix for the
  machine has been tested (see Phase 2).
- Do not set an `lsm=` string in `boot.kernelParams`; NixOS asserts against it
  when `security.lsm` is in use. Enable AppArmor through the option instead.

---

## 4. Phase 1 — configuration quick wins (no reboot)

Target: one normal rebuild per host, no boot-path changes.

### 1.1 Make the firewall explicit and verify k3s exposure — done

**Where:** `modules/aspects/network.nix`.

Implemented: `networking.firewall.enable = true;` is now stated explicitly in the
network aspect (both hosts import it), so no future module can silently turn the
firewall off. No ports are opened: the NixOS k3s module deliberately opens nothing,
and no service on these hosts needs a LAN listener. The k3s cluster now lives on
`desktop-74` (on-demand, not started at boot), not the laptop.

Do **not** add k3s ports blindly: if `desktop-74` must be reachable over LAN for
agents, add explicit `allowedTCPPorts` with a comment naming the peer, not a
trusted-interface shortcut.

**Verify:**

```sh
sudo nft list ruleset | head -40
ss -tlnp
```

On `desktop-74`, confirm whether `:6443` is reachable from another host on the
LAN while k3s is running. If it is, either accept it explicitly or add a restrictive rule.

**Rollback:** revert the line.

### 1.2 Randomize Wi-Fi MAC addresses

**Where:** `modules/aspects/network.nix`.

**Change:**

```nix
networking.networkmanager = {
  enable = true;
  wifi = {
    # Default is "preserve". "stable-ssid" keeps a different MAC per network,
    # which avoids vendor-OUI tracking without breaking captive portals that
    # remember the device. Use "random" if you do not care about that.
    macAddress = "stable-ssid";
    scanRandMacAddress = true;
  };
};
```

Per-profile overrides can be added with
`networking.networkmanager.ensureProfiles.profiles.<name>.wifi.cloned-mac-address`
when a specific network needs a fixed address.

**Verify:** connect to a network and compare
`ip link show <iface>` with the hardware address from `ethtool -P <iface>`.

**Rollback:** set `macAddress = "preserve"`.

### 1.3 Do not power Bluetooth on at boot

**Where:** `modules/aspects/hardware-support.nix`.

**Change:**

```nix
hardware.bluetooth = {
  enable = true;
  powerOnBoot = false;
};
```

`desktop-74` additionally sets `FastConnectable = true`; keep it only if the
wireless keyboard/mouse latency is needed. `powerOnBoot = false` lets the user
turn the radio on when needed instead of leaving BlueZ discoverable-capable at
every boot.

**Verify:** after rebuild and reboot, `bluetoothctl show | grep Powered`
should report `Powered: no`.

**Rollback:** remove `powerOnBoot`.

### 1.4 Tighten the Nix daemon's user surface

**Where:** `modules/aspects/nix.nix`.

`trusted-users` already defaults to `[ "root" ]` in NixOS, so no change is
needed there. `allowed-users` defaults to `[ "*" ]`, which lets any local
account use the daemon. Restrict it to the accounts that actually build:

```nix
nix.settings.allowed-users = [ "root" "@wheel" ];
```

**Verify:** `nix show-config | grep -E 'allowed-users|trusted-users'`.

**Rollback:** remove the line (restores `*`).

### 1.5 Remove the unused `hyprfm` flake input

**Where:** `flake.nix`.

The aspect was dropped in `dd7df0c`; the input is still declared and locked.
Delete the `hyprfm` block, then run `nix flake lock` so the lock file drops the
node.

**Verify:** `nix flake metadata --json | jq '.locks.nodes | keys'` no longer
contains `hyprfm`; `nix flake check` passes.

**Rollback:** restore the block and re-lock.

**Applied:** the input and its five locked nodes (`hyprfm`, `ghostty`, `quill`,
`quill-icons`, `hyprfm/nixpkgs`) are gone; `flake.lock` only contains
`flake-parts`, `hjem`, `import-tree`, `nixpkgs`, `nixpkgs-lib`, `pkgvuln`.
`nix flake check --no-build` passes, and both host toplevels build to the same
store paths they had at the previous commit, so the removal is
output-neutral.

### 1.6 Harden Firefox policies and stop the mutable extension fetch

**Where:** `modules/aspects/firefox.nix`.

Bitwarden is already the password manager, so the built-in store should be off.
Add a baseline policy set and lock the defaults that users rarely need:

```nix
policies = {
  PasswordManagerEnabled = false;
  OfferToSaveLogins = false;
  AutofillCreditCardEnabled = false;
  SearchSuggestEnabled = false;
  EnableTrackingProtection = {
    Value = true;
    Locked = true;
    Cryptomining = true;
    Fingerprinting = true;
  };
  Permissions = {
    Location = { BlockNewRequests = true; Locked = true; };
    Notifications = { BlockNewRequests = true; Locked = true; };
    Camera = { BlockNewRequests = true; };
    Microphone = { BlockNewRequests = true; };
  };
  DNSOverHTTPS = { Enabled = true; Locked = true; };
};
```

Do not lock `Permissions.Camera/Microphone` if video calls are a normal use
case; block-by-default with an unlockable prompt is a reasonable middle ground.
Keep `ExtensionSettings` working, but prefer pinned store paths: add
`nix-community/firefox-addons` as a flake input and assign
`programs.firefox.extensions` from `pkgs.firefox-addons` (confirm the attribute
names in the pinned input: `ublock-origin`, `bitwarden-password-manager`).
That replaces the runtime `latest.xpi` fetch with a hash-pinned package.

**Verify:** `about:policies` shows the policies as active, and
`about:addons` still lists both extensions.

**Rollback:** remove the policy set / restore `ExtensionSettings`.

### 1.7 Surface `pkgvuln` findings

**Where:** `modules/aspects/pkgvuln.nix`.

`pkgvuln` currently maps exit 2/3 ("findings") to success, so an `OnFailure=`
unit will never fire for actual findings. Pick one of these:

- Add an `ExecStopPost` that inspects `$EXIT_STATUS` and writes a warning to
  the journal plus a flag file in the user's state directory for the Noctalia
  widget to read.
- Or keep the unit's success semantics but add a separate daily
  `pkgvuln-report` check whose non-zero result triggers a notification.

Whichever is chosen, the notification must go through the user's D-Bus session
(`DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus`) if it uses
`notify-send`.

Do **not** add a brotli whitelist entry. The pinned nixpkgs now carries brotli
1.2.1, and the Pi overlay that this plan originally assumed was still needed is
obsolete: see 1.9.

**Verify:** run `pkgvuln-report` and confirm the widget still renders, then
temporarily force a findings exit and confirm the alert path fires.

**Rollback:** revert the unit edits.

### 1.8 Keep secrets out of Git by default

**Where:** `.gitignore`.

Add the paths that future secret tooling and local experiments will use:

```gitignore
# local secret material (sops/agenix age keys, kubeconfigs, tokens)
*.age
*.key
/secrets/
/kubeconfig*
```

This is defence in depth, not a substitute for Phase 4.

**Verify:** `git status --short` after creating a dummy `local.key`.

### 1.9 Remove the obsolete Pi Node overlay — done

**Where:** `modules/aspects/pi.nix`.

No brotli workaround is needed any more, and the one in `pi.nix` never fixed
the issue it describes. Evidence from the pinned nixpkgs
(`d5cc6833999746cffdfe0598f7bc801a57b887a9`):

- `pkgs.brotli.version` is `1.2.1`; `nodejs-24.22.2` and `nodejs-26.13.1` both
  have a RUNPATH to `brotli-1.2.1-lib`, because Nixpkgs builds Node with
  `--shared-brotli` (`pkgs/development/web/nodejs/nodejs.nix` includes
  `brotli` in `sharedLibDeps`).
- Node's source tarball still contains `deps/brotli` 1.2.0 in Node 24.22.2, but
  that copy is not compiled for the Nixpkgs build. In Node 26.13.1 the vendored
  copy happens to be 1.2.1, which is not why the system is fixed.
- At the commit that added the overlay (`3f6a9fe`), the pinned nixpkgs carried
  system brotli 1.2.0, so moving from `nodejs_24` to `nodejs_26` still linked
  the same vulnerable 1.2.0 shared library. The overlay changed the Node major
  version, not the brotli version.
- The nixpkgs update in `0959128` moved the pin to brotli 1.2.1; the overlay
  has been redundant since then.

Applied: the `nixpkgs.overlays` block and its comment were deleted, leaving the
upstream `pkgs.pi-coding-agent` in place. The only side effect is that Pi runs
on `nodejs_24` (which links the fixed shared brotli) while the user profile
keeps `nodejs_26`; that adds a second Node runtime to the closure but removes a
local rebuild of Pi on every nixpkgs update. If the single-runtime property
ever becomes important, upstream Pi to use `nodejs_26` rather than restoring a
local overlay.

**Verified:** `nix flake check --no-build` passes, both host toplevels build,
and the Pi closure contains `nodejs-24.22.2` with `brotli-1.2.1-lib`.
`git grep -n 'CVE-2026-111497'` returns nothing.

### 1.10 Phase 1 acceptance

- [x] `networking.firewall.enable = true;` is stated explicitly in `modules/aspects/network.nix` and evaluates to `true` on both hosts.
- [ ] `nix flake check` passes.
- [ ] Both hosts rebuild with `nixos-rebuild switch`.
- [ ] No new TCP listeners appear (`ss -tlnp`).
- [ ] `about:policies` shows the Firefox baseline.
- [x] `hyprfm` is gone from `flake.lock`.
- [x] The Pi overlay/comments are gone or rewritten without the brotli claim.
- [ ] The pkgvuln alert path has been exercised.

---

## 5. Phase 2 — kernel/userspace hardening baseline (reboot)

Create `modules/aspects/hardening.nix` and import it in both host modules next to
`aspects.security`. Keep the merge conservative; the "optional" items are
separate decisions, not part of the first switch.

### 2.1 Baseline aspect

```nix
{
  flake.modules.nixos.hardening = {
    boot.kernelParams = [
      "slab_nomerge"
      "init_on_alloc=1"
      "init_on_free=1"
      "page_alloc.shuffle=1"
      "pti=on"
      "vsyscall=none"
      "debugfs=off"
    ];

    boot.kernel.sysctl = {
      "kernel.kptr_restrict" = 2;
      "kernel.dmesg_restrict" = 1;
      "kernel.yama.ptrace_scope" = 1;
      "kernel.unprivileged_bpf_disabled" = 1;
      "kernel.perf_event_paranoid" = 3;
      "net.core.bpf_jit_harden" = 2;
      "net.ipv4.tcp_syncookies" = 1;
      "fs.protected_fifos" = 2;
      "fs.protected_regular" = 2;
    };

    # AppArmor: adds "apparmor" to security.lsm and apparmor=1. The baseline
    # only loads profiles shipped by the packages you list; the benefit grows
    # as profiles are added, so treat this as the base, not the whole control.
    security.apparmor.enable = true;

    security.protectKernelImage = true;
    security.forcePageTableIsolation = true;

    boot.blacklistedModules = [
      "cramfs"
      "freevxfs"
      "jffs2"
      "hfs"
      "hfsplus"
      "udf"
      "dccp"
      "sctp"
      "rds"
      "tipc"
    ];

    services.journald.extraConfig = ''
      SystemMaxUse=1G
      SystemMaxFileSize=100M
    '';
  };
}
```

Notes and interactions:

- `debugfs=off` may break a few diagnostics tools; if one is needed, mount
  debugfs explicitly for that session instead of weakening the default.
- `fs.protected_fifos/regular` may require newer kernel support; both are
  available on the current 7.3.x kernel.
- `security.apparmor.enable` changes the LSM list and requires a reboot. Verify
  `cat /sys/kernel/security/lsm` includes `apparmor` afterwards.
- Keep `security.allowUserNamespaces = true`; Nix's sandbox and the browser
  sandboxes need it, and NixOS asserts on the combination.
- The sysctl `kernel.unprivileged_bpf_disabled` is already `2` on the running
  kernel; setting `1` is harmless and documents intent.

### 2.2 Optional hardening — evaluate separately

These are not in the baseline because each can break real workflows. Test them
as a separate generation on one host, with a rollback entry ready.

| Option | Benefit | Risk / test |
| --- | --- | --- |
| `security.lockKernelModules = true` | Blocks module loading after boot | Breaks hotplug hardware whose module was not loaded at boot. The NixOS module preloads filesystem modules, but USB/Bluetooth/GPU hotplug must be tested. Add needed modules to `boot.kernelModules` first. |
| `boot.kernelParams = [ "module.sig_enforce=1" ]` | Rejects unsigned kernel modules | Breaks out-of-tree modules. Confirm the current config has none, and check firmware-related modules after each kernel bump. |
| `boot.kernelParams = [ "oops=panic" ]` | Converts an oops into a panic instead of a possibly corrupted kernel | Availability risk on flaky drivers; not recommended on a laptop used for development. |
| `security.allowSimultaneousMultithreading = false` | Suppresses some cross-thread cache attacks | Large performance cost; the threat is largely unproven. Leave enabled unless the machine runs untrusted code concurrently. |
| `security.virtualisation.flushL1DataCache = "always"` | Helps when running untrusted VMs | Only relevant if VMs are used; measure the cost. |
| `security.auditd.enable = true` plus rules | Local accountability for privilege changes | Noise and tuning work; useful on the laptop with k3s, optional on the desktop. |

### 2.3 Sudo and PAM decisions

- Keep `security.sudo.wheelNeedsPassword = true` (default). Explicitly set it
  in `security.nix` so it is visible.
- Add `security.sudo.extraConfig = "Defaults timestamp_timeout=5"` if the
  default 15-minute ticket is too long for the machine's exposure.
- **Do not enable `security.pam.services.login.logFailures` yet.** It inserts
  `pam_faillock`, whose counter sees the empty-password submits that
  `noctalia.nix` deliberately permits (`allow_empty_password = true`) and the
  fallback after a failed YubiKey touch. The result is a lockout path that the
  current `sufficient` design was explicitly built to avoid. If faillock is
  wanted, first change the Noctalia unlock flow (dummy character or a separate
  PAM service) and tune `deny`/`unlock_time` in `/etc/security/faillock.conf`.
- `security.pam.services.<name>.failDelay.enable` can add a per-service delay
  without fail counting, but it is independent of the YubiKey fallback and
  should be tested on `login` before trusting it.

### 2.4 Phase 2 acceptance

- [ ] Both hosts boot twice with the new generation.
- [ ] `cat /sys/kernel/security/lsm` contains `apparmor`.
- [ ] `sysctl kernel.dmesg_restrict kernel.kptr_restrict kernel.perf_event_paranoid`
      report the expected values.
- [ ] USB, Bluetooth, Wi-Fi, external display, audio, and suspend still work.
- [ ] `dmesg` no longer reveals addresses to an unprivileged user.
- [ ] Rollback generation remains in the boot menu.

---

## 6. Phase 3 — disk and boot integrity (maintenance window)

This phase changes the boot path and can destroy data. Do not start it without a
verified backup and a recovery USB containing the current generation.

### 3.1 Preconditions

- [ ] Full backup of `/home`, `/etc`, `/var/lib` (at minimum k3s data if it
      matters) to a separate disk.
- [ ] Recovery USB with a NixOS installer or live system that can run
      `cryptsetup`, `sbctl`, and mount the ESP.
- [ ] Record the current `lsblk`, `blkid`, `/etc/fstab`, and
      `bootctl status` output.
- [ ] Take a LUKS header backup immediately after creating the container:
      `cryptsetup luksHeaderBackup ... --header-backup-file ...` stored off the
      machine. Without it, a damaged header is unrecoverable.
- [ ] Confirm the laptop does not rely on hibernation. `randomEncryption` swap
      and hibernation are mutually exclusive.

### 3.2 Secure Boot first (before TPM enrolment)

Enable lanzaboote and sign the boot chain **before** enrolling a TPM policy:
PCR 7 reflects the Secure Boot state, so enrolling first and enabling Secure
Boot second invalidates the policy and forces re-enrolment.

```nix
# flake.nix
inputs.lanzaboote = {
  url = "github:nix-community/lanzaboote";
  inputs.nixpkgs.follows = "nixpkgs";
};

# modules/aspects/boot.nix (or the host module)
boot.loader.systemd-boot.enable = lib.mkForce false;
boot.lanzaboote = {
  enable = true;
  pkiBundle = "/var/lib/sbctl";
};
```

Setup sequence:

1. Rebuild and reboot into the lanzaboote generation once with Secure Boot
   still disabled; confirm the system boots.
2. `sudo sbctl create-keys`, then `sudo sbctl enroll-keys -m` (Microsoft
   certificates included only if the option ROMs/GPU need them; otherwise use
   the minimal enrolment and test).
3. Rebuild, reboot, and verify `bootctl status` reports Secure Boot enabled and
   the kernel/UKI are signed.
4. Keep the old systemd-boot generation available until the signed path has
   booted twice.

**Interaction with the boot-entry limit:** `boot.loader.systemd-boot.configurationLimit`
is a systemd-boot option; lanzaboote exposes its own generation limit in the
pinned release. Set the equivalent bound explicitly so the ESP cannot fill with
signed UKIs.

**Rollback:** boot the recovery USB, restore Secure Boot to setup mode, and boot
the previous generation. Do not delete the ESP contents until the new path is
proven.

### 3.3 Encrypt the root filesystem

Preferred: back up, reinstall with LUKS2, restore. In-place
`cryptsetup reencrypt` is possible on ext4 but is slower, riskier, and harder to
undo. Whichever route is chosen, use LUKS2 and keep a passphrase slot.

```nix
# modules/hosts/laptop-31.nix / desktop-74.nix, or a shared disk aspect
boot.initrd.luks.devices.cryptroot = {
  device = "/dev/disk/by-uuid/<new LUKS partition UUID>";
  # allowDiscards leaks which blocks are unused; enable only if the SSD's
  # long-term health needs it, and prefer periodic fstrim over continuous discard.
  allowDiscards = true;
};
fileSystems."/".device = "/dev/mapper/cryptroot";
```

**Verify:** `sudo cryptsetup luksDump /dev/nvme0n1pX`, then reboot twice and
confirm the passphrase prompt is the one you expect. Only then remove the old
plaintext root or repurpose it.

### 3.4 Enrol TPM2 and the YubiKey

After Secure Boot is active and the system boots reliably:

```sh
# TPM2 + PIN (PCR 7: Secure Boot policy/keys; stable across kernel updates)
sudo systemd-cryptenroll --tpm2-device=auto --tpm2-pcrs=7 \
  --tpm2-with-pin=yes /dev/nvme0n1pX

# Reuse the existing YubiKey as a LUKS FIDO2 factor
sudo systemd-cryptenroll --fido2-device=auto /dev/nvme0n1pX
```

Guidance:

- Prefer PCR 7 over PCR 11 initially. PCR 11 measures the UKI and changes on
  every kernel/initrd update, so a PCR 11-only policy would need re-enrolment
  after each rebuild unless a signed PCR policy (`systemd-pcrlock` or
  `--tpm2-public-key`/`--tpm2-public-key-pcrs`) is adopted.
- A TPM-only policy does not resist an attacker who can move the disk to a
  machine with the same PCR values; the PIN (or passphrase) is the real second
  factor. Keep both.
- The old `fido2`/`fido2luks` LUKS options are deprecated in this nixpkgs in
  favour of `systemd-cryptenroll`; use the latter so the key is a normal LUKS
  slot.
- Test the YubiKey unlock path, then the TPM+PIN path, then reboot twice before
  declaring success. Keep the passphrase slot as the recovery path.

### 3.5 Encrypt swap

`desktop-74` currently gets its swap from `systemd-gpt-auto-generator`, not
from the NixOS config. Simply adding `swapDevices` with `randomEncryption` will
conflict with that auto-activation and, because the UUID is erased on each
boot, must reference the partition by **partuuid** (or a stable path), not UUID.

Sequence:

1. Confirm what activates the current swap:
   `systemctl list-units --type=swap` and `swapon --show`.
2. Stop auto-discovery of the swap partition by changing its GPT type away from
   Linux swap (or add `systemd.gpt_auto=no` to the kernel command line only
   while testing), then reboot.
3. Declare the encrypted swap explicitly:

```nix
swapDevices = [
  {
    device = "/dev/disk/by-partuuid/<partuuid>";
    randomEncryption.enable = true;
  }
];
```

4. Reboot and verify `swapon --show` lists the dm-crypt device, and
   `lsblk --fs` shows the swap partition without a readable filesystem
   signature.

Repeat for `laptop-31` (it declares the swap partition by UUID today, so it has
the same UUID-erasure problem once random encryption starts).

**Hibernation:** do not enable hibernation on a `randomEncryption` swap; the
key is gone after power loss. If hibernation is required, use a persistent
LUKS-encrypted swap instead and document the change.

### 3.6 Firmware settings (physical access)

- Set a firmware/BIOS administrator password.
- Disable boot from USB, optical, and network after the recovery USB is no
  longer needed (or keep USB boot but require the firmware password).
- Enable IOMMU/VT-d if it is not already on.
- After the reboot, run `sudo fwupdmgr security` and record the HSI result;
  it reports Secure Boot, TPM, and firmware update state in one place.

### 3.7 Phase 3 acceptance

- [ ] Secure Boot reports enabled in `bootctl status`.
- [ ] The LUKS passphrase, YubiKey, and TPM+PIN each unlock the root volume.
- [ ] Two consecutive reboots succeed with the signed boot chain.
- [ ] `swapon --show` shows an encrypted device; no plaintext swap partition is
      active.
- [ ] A LUKS header backup exists off the machine.
- [ ] The recovery USB can mount and repair the system.
- [ ] `fwupdmgr security` shows no unexpected HSI failures.

---

## 7. Phase 4 — Kubernetes and secret trust boundaries (laptop-31)

### 4.1 Move RustFS/S3 credentials out of the Nix store

Current state: `AWS_ACCESS_KEY_ID`/`AWS_SECRET_ACCESS_KEY` are literal strings in
`modules/aspects/omnigraph-cluster.nix`, and the manifests are rendered into the
world-readable store. Choose one of these, in increasing order of effort:

1. **Accept the dev-only risk explicitly.** Only defensible if the cluster is
   bound to loopback, the LAN cannot reach it, and the credential is documented
   as non-production. Add a comment with an expiry/review date.
2. **Generate the credential once and store it in `/var/lib`.** A small systemd
   oneshot (0600, root) creates a random pair if absent, writes a Kubernetes
   `Secret` through `k3s kubectl`, and the Deployment reads it with
   `secretKeyRef`. The store then contains only the bootstrap logic, not the
   secret. This is the smallest change that removes plaintext from Git/store.
3. **Adopt sops-nix or agenix.** Decrypt at activation into a root-only runtime
   path, then either write a Kubernetes `Secret` or project the file into the
   pod. This is the right answer once more secrets exist (kubeconfigs, tokens,
   future database passwords).

Do not put an encrypted `Secret` in `services.k3s.manifests` and assume it is
protected: the manifest is still rendered into the store as plaintext unless
the secret is injected at activation time.

**Also consider** `--secrets-encryption` in `services.k3s.extraFlags` (k3s
supports it) so the API server encrypts Secrets at rest in its datastore. It
does not protect manifests in the Nix store, but it protects the cluster's own
copies.

### 4.2 Require authentication on omnigraph

`--unauthenticated` means any local process and any browser page that can reach
`127.0.0.1:8080` can read and mutate graphs. Add a bearer token/API key
(the CLI and server both support authenticated targets), generated by the same
runtime-secret mechanism as 4.1. Keep the loopback bind; it is a useful second
layer, not a substitute for auth.

**Verify:** `curl -i http://127.0.0.1:8080/healthz` still works anonymously
only if that endpoint is meant to be public; `curl` a data endpoint without the
token and confirm it is rejected.

### 4.3 Reduce the k3s admin kubeconfig to root-only

The group-readable config is a deliberate convenience, but membership in
`k3s` is root-equivalent. Choose one:

- **Keep it** and document it as an accepted risk with a review date. This is
  reasonable only while the cluster is a local development sandbox.
- **Remove the group access**: drop `--write-kubeconfig-mode=0640` and
  `--write-kubeconfig-group=k3s`, remove `welociraptor` from the `k3s` group,
  and use `sudo k3s kubectl` or a root-owned wrapper. This costs convenience
  on every command.
- **Use a scoped kubeconfig**: create a ServiceAccount/ClusterRole limited to
  the namespaces the user actually develops in, and put *that* kubeconfig in
  the home directory. This is the best usability/security tradeoff but needs
  maintenance when RBAC changes.

If the cluster remains group-admin, at minimum ensure the firewall does not
expose `:6443` to the LAN and that the feature gates in `k3s.nix`
(`PodCertificateRequest`, `ClusterTrustBundle`) are only enabled while the
Agent Substrate work needs them.

### 4.4 Stop running the control plane by default

Optional but high value: move the `k3s` and `omnigraph-cluster` imports out of
the base `laptop-31` module and into a NixOS specialisation or a separate host
configuration (`laptop-31-dev`). The machine then boots without an API server,
beta feature gates, and a background controller set; you opt in for a
development session. Tradeoff: the cluster is not running when you return to
it, and specialisation switching is a little less convenient than
`nixos-rebuild switch`.

If specialisations are used, confirm that `/var/lib/rancher` (the datastore)
is shared between them and that a k3s binary downgrade cannot happen when
switching back to a newer base generation.

### 4.5 Improve the workload security context

The omnigraph containers already drop all capabilities, run non-root, and use a
read-only root filesystem. Add:

```yaml
securityContext:
  seccompProfile:
    type: RuntimeDefault
```

to both the init container and the server container. Also consider a
default-deny egress `NetworkPolicy` for the omnigraph pod that allows only DNS
and `rustfs.ate-system.svc:9000`; the server needs nothing else at runtime.
Pin any future images by digest rather than by a mutable tag (`amazon/aws-cli`
is already digest-pinned; keep that pattern).

### 4.6 Phase 4 acceptance

- [ ] No credential literal appears in `git grep -nE 'AWS_(ACCESS|SECRET)'`.
- [ ] The pod obtains credentials through a Secret or a runtime file, not
      through the manifest env block.
- [ ] An unauthenticated request to a data endpoint is rejected.
- [ ] The chosen kubeconfig story is documented (accepted risk or scoped
      credential).
- [ ] `sudo k3s kubectl -n ate-system get pods` shows the workload healthy.
- [ ] `ss -tlnp` on the laptop shows whether `:6443` is exposed, and the answer
      matches the written policy.

---

## 8. Phase 5 — patch cadence, monitoring, and ongoing review

### 5.1 Patch cadence (implemented)

- CI (`.github/workflows/update-flake-lock.yml`) runs `nix flake update
  nixpkgs` on Sunday, evaluates both hosts, and commits the lock directly to
  `main`.
- `modules/aspects/nix.nix` enables `system.autoUpgrade` against
  `github:welociraptor/nixos#<hostname>`, at 07:17, 13:17 and 19:17 with a
  ten-minute randomized delay. It rebuilds whatever is committed on `main`; it
  does not update the lock.
- The desktop uses `operation = "switch"`. The laptop uses `operation =
  "boot"`, so a deployment never restarts services under a running session;
  the user applies it with the next reboot.
- `allowReboot = false` on both hosts. Kernel updates still leave the running
  kernel in place until the user reboots.
- `OnFailure` starts `nixos-upgrade-alert.service`, which sends a critical
  desktop notification through the user's session bus and always writes the
  failure to the journal.

Bootstrap ordering matters: push the commit that enables autoUpgrade **before**
activating it. Otherwise the first run deploys `main` without the update unit
and removes it again.

Keep GC at two weeks and the 10-entry boot menu as the rollback window. After
each kernel bump, re-run the Phase 3 unlock tests if TPM/UKI policy is in use.
If failures repeat hourly, fix the pin rather than leaving the alert to fire on
every run.

### 5.2 Make findings visible

- Route `pkgvuln` findings to a notification or a state file (see 1.7).
- Review the whitelist monthly; entries are version-pinned, so stale ones
  disappear naturally, but the comments should be updated when upstream fixes
  land.
- Optionally enable `security.auditd` on the laptop and watch for
  `execve`/`setuid` events from the k3s service account and your user. Start
  with a small rule set; an un tuned auditd is mostly noise.

### 5.3 Revisit the accepted risks

- **Brotli CVE**: resolved. The current pin has brotli 1.2.1, Nixpkgs builds
  Node against the shared system brotli, and the stale Pi overlay/comment was
  removed in 1.9. There is nothing to track or whitelist; do not add a brotli
  whitelist entry.
- **Logseq AppImage**: hash-pinned but an opaque Electron bundle with its own
  updater and telemetry. If it becomes important, prefer the nixpkgs package or
  run it under a bubblewrap profile with a scoped home directory.
- **Bitwarden**: the vault is cloud-hosted; the local policy only limits
  browser-side exposure. Keep the browser extension pinned and the master
  password strong.
- **No SSH**: good. If remote access is ever needed, add it as an explicit
  aspect with key-only auth, no root login, and a firewall rule scoped to the
  peer, rather than enabling `services.openssh` globally.
- **User password management**: `users.mutableUsers = false` plus a
  `hashedPasswordFile` from sops/agenix would make the account declarative and
  remove the `passwd` path. It also removes a recovery route, so only adopt it
  after the secret tooling is proven and a recovery credential is stored
  off-machine.
- **Faillock**: revisit only after the Noctalia empty-password interaction is
  resolved.

### 5.4 Phase 5 acceptance

- [x] A written policy exists for how and when the flake pin advances.
- [ ] The first post-plan `nix flake update` has been reviewed and rebuilt on
      both hosts.
- [ ] `pkgvuln` has produced at least one visible finding notification or state
      file.
- [ ] The accepted-risk list has owners/review dates (even if the owner is
      "future me").

---

## 9. Verification reference

```sh
# Configuration evaluates and builds
nix flake check
nixos-rebuild build --flake .#desktop-74
nixos-rebuild build --flake .#laptop-31

# Boot / firmware
bootctl status
sudo fwupdmgr security
cat /sys/kernel/security/lsm
cat /sys/module/apparmor/parameters/enabled

# Kernel hardening
sysctl kernel.kptr_restrict kernel.dmesg_restrict kernel.perf_event_paranoid \
       kernel.unprivileged_bpf_disabled kernel.yama.ptrace_scope
cat /proc/cmdline

# Disk / encryption
lsblk -o NAME,FSTYPE,TYPE,MOUNTPOINTS,SIZE
sudo cryptsetup luksDump /dev/nvme0n1pX
swapon --show
systemctl list-units --type=swap

# Network exposure
sudo nft list ruleset
ss -tlnp
ss -ulpn

# Nix daemon trust
nix show-config | grep -E 'allowed-users|trusted-users|trusted-public-keys'

# k3s / secrets
sudo k3s kubectl get pods -A
sudo k3s kubectl -n ate-system get secret
git grep -nE 'AWS_(ACCESS|SECRET)|PASSWORD|TOKEN|API_KEY'
```

---

## 10. Execution order and estimated effort

| Order | Work                                                       | Effort      | Blast radius        |
| ----- | ---------------------------------------------------------- | ----------- | ------------------- |
| 1     | Phase 1 quick wins                                         | 1–2 hours   | low                 |
| 2     | Phase 2 hardening aspect + one reboot test                 | 2–3 hours   | medium (boot/drivers) |
| 3     | Phase 4.1–4.3 secrets/auth/kubeconfig (can precede Phase 3) | half day    | low–medium          |
| 4     | Phase 3.2 Secure Boot                                      | half day    | high (boot path)    |
| 5     | Phase 3.3–3.5 LUKS + TPM/FIDO2 + swap                      | 1–2 days    | highest (disk)      |
| 6     | Phase 4.4–4.5 dev gating and workload policy               | half day    | low                 |
| 7     | Phase 5 cadence and monitoring                             | ongoing     | low                 |

Phase 4 can be done before Phase 3. Do Phase 3 as a single maintenance session
per host, starting with the laptop (it has the swap and the most sensitive
travel profile), then the desktop.

---

## 11. Open questions to resolve before implementation

1. **Hibernation:** does either host need it? If yes, encrypted swap must be
   persistent LUKS, not `randomEncryption`.
2. **Remote k3s access:** are agents or other machines expected to reach the
   laptop's API server over the LAN? This determines whether 6443 needs an
   allow rule or must be restricted to pods/localhost.
3. **k3s convenience vs. isolation:** is admin-kubeconfig access for the daily
   user acceptable permanently, or should it be scoped to namespaces?
4. **Secure Boot enrolment:** are any option-ROM/GPU drivers unsigned? This
   decides whether `sbctl enroll-keys -m` is required.
5. **Update policy:** automatic rebuild vs. manual weekly review. The answer
   determines whether `system.autoUpgrade` and a flake-update timer are added.
6. **AppArmor scope:** is the goal just the baseline, or should profiles be
   added for Firefox, Logseq, and the k3s components?
7. **Secret tooling:** is a new flake input (sops-nix/agenix) acceptable, and
   where is the age/SSH identity backed up? This is the bootstrap dependency for
   4.1 and the declarative-password option.