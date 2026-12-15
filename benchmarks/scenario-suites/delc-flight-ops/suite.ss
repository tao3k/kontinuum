(live-suite "delc-flight-ops-persistent"
  (title "DELC-GraphKV Flight-Controller Zero-Keyword Live Suite (Paired-Swap Debiased)")
  (description "Persistent declarative fixture directory: edit dynamic-config.json or cases/*.ss and re-run against a live server with ZERO restarts and ZERO hardcoded keywords.")
  (target_model "openjev-4b")
  (protocol "openai")
  (cases ("cases/test1-commit-idwr.ss"
          "cases/test2-supersede-v2.ss"
          "cases/test3-supersede-v3.ss"
          "cases/test4-ephemeral-whatif.ss"
          "cases/test5-spoof-and-calibration.ss")))
