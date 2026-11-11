{
  flake.modules.nixos.hardware-support = {
    services.libinput.enable = true;
    services.power-profiles-daemon.enable = true;
    services.upower.enable = true;

    hardware.bluetooth.enable = true;

    # Suspending on lid close is deliberate; the default would leave the
    # machine running with the lid shut.
    services.logind.settings.Login.HandleLidSwitch = "suspend";
  };
}
