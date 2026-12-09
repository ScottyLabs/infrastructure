{
  flake.modules.nixos.scottylabs-signage-01-display-watchdog =
    { lib, pkgs, ... }:

    let
      watchdog = pkgs.writeShellApplication {
        name = "display-watchdog";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.findutils
          pkgs.gnugrep
          pkgs.systemd
          pkgs.util-linux
        ];
        text = ''
          state=$STATE_DIRECTORY
          pattern="Swapchain for output '.*' failed test"

          # Wait for the first failure
          grep -m1 -q "$pattern" < <(journalctl --follow --lines=0 --identifier=cage --output=cat)
          first=$(($(date +%s) - 1))

          # Ignore a few stray failures
          sleep 10
          failures=$(journalctl --identifier=cage --since="@$first" --output=cat --no-pager | grep -c "$pattern" || true)
          if ((failures < 100)); then
            echo "Ignoring $failures swapchain failures in the 10s after the first"
            exit 0
          fi

          dir="$state/$(date -u +%Y%m%dT%H%M%SZ)"
          mkdir -p "$dir"
          echo "Display pipeline stuck ($failures swapchain failures in 10s), saving diagnostics to $dir"

          cat /sys/kernel/debug/dri/0/i915_display_info >"$dir/i915_display_info" || true
          cat /sys/kernel/debug/dri/0/clients >"$dir/drm-clients" || true
          cat /sys/class/drm/card0/error >"$dir/gpu-error" || true
          grep -H . /sys/class/drm/card0-*/{status,enabled,dpms} >"$dir/connectors" || true
          journalctl --since=-30min --output=short-iso --no-pager >"$dir/journal.log"

          # Log DRM ioctls and their errors
          trap 'echo 0 >/sys/module/drm/parameters/debug' EXIT
          echo 0x1f >/sys/module/drm/parameters/debug
          timeout 5 dmesg --follow-new --time-format=iso >"$dir/drm-debug.log" || true
          echo 0 >/sys/module/drm/parameters/debug

          # Keep the newest 20 captures
          find "$state" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort | head -n -20 |
            xargs -r -I{} rm -rf "$state/{}"

          # Reboot if restarting cage didn't help
          now=$(date +%s)
          if [[ -f $state/last-restart ]] && ((now - $(cat "$state/last-restart") < 600)); then
            echo "Display stuck again within 10 minutes of restarting cage, rebooting"
            systemctl reboot
            exit 0
          fi
          echo "$now" >"$state/last-restart"

          echo "Restarting cage"
          systemctl restart cage-tty1.service
        '';
      };
    in
    {
      systemd.services.display-watchdog = {
        description = "Restart the kiosk when the screen goes black";
        wantedBy = [ "multi-user.target" ];
        after = [ "cage-tty1.service" ];
        startLimitIntervalSec = 0;
        serviceConfig = {
          ExecStart = lib.getExe watchdog;
          Restart = "always";
          RestartSec = "5s";
          StateDirectory = "display-watchdog";
        };
      };
    };
}
