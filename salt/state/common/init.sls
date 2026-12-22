# Not timezone.system: its module randomly fails to load during a highstate.
common_timezone_utc:
  cmd.run:
    - name: timedatectl set-timezone Etc/UTC && timedatectl set-local-rtc 0
    - unless: timedatectl show | grep -qx Timezone=Etc/UTC && timedatectl show | grep -qx LocalRTC=no
