# Only one of the two IPA replicas reboots itself, so they never go down together.
auto_updates:
  reboot: {{ 'when-needed' if grains['id'] == 'sea1-ipa.generalprogramming.org' else 'never' }}
