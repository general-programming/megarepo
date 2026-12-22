# Each job must be a mapping. As a list of one-key maps, every tick of the
# minion's scheduler throws and no job, highstate included, ever runs.
schedule:
  highstate:
    function: state.highstate
    hours: 4
    splay: 3600
  salt_minion_slowtop:
    function: state.top
    args:
      - slowtop.sls
    days: 7 # the scheduler has no weeks unit, and ignores it silently
    splay: 3600
