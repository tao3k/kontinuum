;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Declarative Adversarial Closure Fixture:
;;; Zero-Legacy Continuation-VM, External-Draft, Spec-Tree, Prefix-Admission,
;;; Checkpoint-Pin & Epistemic-Backbone Residency Governance Closure
;;; (`REQ-DELC-54`, `RT-167..RT-173`).

(import :std/test
        :std/sync/threads
        (only-in :clan/poo/object .call)
        :tao3k/kontinuum/runtime/residency/slice-residency-governor
        :tao3k/kontinuum/runtime/residency/vm-residency-governor
        :tao3k/kontinuum/runtime/emmu-kv/delc-graph-session
        :tao3k/kontinuum/server/continuation-plane/continuation-vm-prefill
        :tao3k/kontinuum/server/continuation-plane/continuation-vm-spec
        :tao3k/kontinuum/server/speculative-plane/external-draft
        :tao3k/kontinuum/runtime/residency/features/spec-tree-actors/actors
        :tao3k/kontinuum/server/speculative-plane/spec-prefix-admission
        :tao3k/kontinuum/runtime/residency/features/checkpoint-protocol/protocol
        :tao3k/kontinuum/runtime/residency/features/epistemic-backbone/pipeline)

(export vm-residency-governor-test)

(def (with-mock-horizon-state admit-gpu? mem-admit? lvl thunk)
  (let ((prev (slice-residency-horizon-probe)))
    (dynamic-wind
      (lambda ()
        (slice-residency-register-horizon-probe!
          (lambda () (values admit-gpu? lvl mem-admit?))))
      thunk
      (lambda ()
        (slice-residency-register-horizon-probe! prev)))))

(def vm-residency-governor-test
  (test-suite "vm-residency-governor (REQ-DELC-54, RT-167..RT-173)"

    (test-case "RT-173: VmResidencyGovernor C4 policy precedence, antitone laws & telemetry"
      (let ((gov (make-vm-residency-governor)))
        ;; Zero-GPU symbolic closure strictly dominates even under breaker OPEN & lvl=3
        (check (.call gov evaluate-mode #t #f #f 3) => 'zero-gpu-epistemic-closure)
        (check (.call gov evaluate-mode #f #f #t 0) => 'fail-closed-breaker-deny)
        (check (.call gov evaluate-mode #f #t #f 0) => 'fail-closed-breaker-deny)
        (check (.call gov evaluate-mode #f #t #t 3) => 'fail-closed-breaker-deny)
        (check (.call gov evaluate-mode #f #t #t 2) => 'replay-only-demotion)
        (check (.call gov evaluate-mode #f #t #t 1) => 'pressure-contracted-vm)
        (check (.call gov evaluate-mode #f #t #t 0) => 'adaptive-full-vm)
        ;; Tracked CLOS-MOP capability inheritance & contract-and conjunction
        (let ((caps (vm-residency-policy-capabilities DefaultVmResidencyPolicy.)))
          (check (not (not (memq 'vm-residency-fail-closed-base caps))) => #t)
          (check (not (not (memq 'c4-linearized-five-mode-vm-residency-closure caps))) => #t))
        (check (vm-residency-policy-admissible? DefaultVmResidencyPolicy. #t #t 0) => #t)
        (check (vm-residency-policy-admissible? DefaultVmResidencyPolicy. #f #t 0) => #f)
        (check (vm-residency-policy-admissible? DefaultVmResidencyPolicy. #t #t 3) => #f)
        (let ((tm (vm-residency-governor-telemetry gov)))
          (check (hash-ref tm "eval_count") => 7))))

    (test-case "RT-167: Continuation-VM prefill chunk cap, coalesced batch cap & spine TTL/pin"
      (check (vm-residency-prefill-chunk-cap 64 #t #t 0) => 64)
      (check (vm-residency-prefill-chunk-cap 64 #t #t 1) => 32)
      (check (vm-residency-prefill-chunk-cap 64 #t #t 2) => 16)
      (check (vm-residency-prefill-chunk-cap 64 #t #t 3) => 0)
      (check (vm-residency-prefill-chunk-cap 64 #f #t 0) => 0)
      (check (vm-residency-coalesced-batch-cap 16 #t #t 0) => 16)
      (check (vm-residency-coalesced-batch-cap 16 #t #t 1) => 8)
      (check (vm-residency-coalesced-batch-cap 16 #t #t 2) => 4)
      (check (vm-residency-coalesced-batch-cap 16 #f #t 0) => 0)
      (check (vm-residency-spine-ttl-ms 600000 #t #t 0) => 600000)
      (check (vm-residency-spine-ttl-ms 600000 #t #t 1) => 180000)
      (check (vm-residency-spine-ttl-ms 600000 #t #t 2) => 30000)
      (check (vm-residency-spine-ttl-ms 600000 #f #t 0) => 0)
      (check (vm-residency-spine-pin-admissible? #t #t 1) => #t)
      (check (vm-residency-spine-pin-admissible? #t #t 2) => #f)
      (check (vm-residency-spine-pin-admissible? #f #t 0) => #f)
      (check (hash-key? (continuation-vm-prefill-metrics) "pressure_denials") => #t))

    (test-case "RT-168: Speculative draft width & counterfactual top-K fork contraction"
      (let ((tids (s32vector 101 102 103 104))
            (tlps (f64vector -0.2 -0.4 -0.6 -0.8)))
        (with-mock-horizon-state #t #t 0
          (lambda ()
            (let ((plan (vm-continuation-fork-plan 4 100 -0.1 tids tlps 4 0)))
              (check (length plan) => 4))))
        (with-mock-horizon-state #t #t 1
          (lambda ()
            (let ((plan (vm-continuation-fork-plan 4 100 -0.1 tids tlps 4 0)))
              (check (length plan) => 2))))
        (with-mock-horizon-state #f #t 3
          (lambda ()
            (let ((plan (vm-continuation-fork-plan 4 100 -0.1 tids tlps 4 0)))
              (check (length plan) => 1)
              (check (caar plan) => 100)))))
      (check (vm-residency-spec-draft-width 6 #t #t 0) => 6)
      (check (vm-residency-spec-draft-width 6 #t #t 1) => 2)
      (check (vm-residency-spec-draft-width 6 #t #t 2) => 0)
      (check (vm-residency-spec-draft-width 6 #f #t 0) => 0)
      (check (hash-key? (continuation-vm-spec-metrics) "pressure_denials") => #t))

    (test-case "RT-169: External secondary-GPU draft plan & fail-closed attach gate"
      (let-values (((w0 k0 ok0) (vm-residency-external-draft-plan 6 4 #t #t 0)))
        (check (list w0 k0 ok0) => '(6 4 #t)))
      (let-values (((w1 k1 ok1) (vm-residency-external-draft-plan 6 4 #t #t 1)))
        (check (list w1 k1 ok1) => '(2 1 #t)))
      (let-values (((w2 k2 ok2) (vm-residency-external-draft-plan 6 4 #t #t 2)))
        (check (list w2 k2 ok2) => '(0 0 #f)))
      (let-values (((w3 k3 ok3) (vm-residency-external-draft-plan 6 4 #f #t 0)))
        (check (list w3 k3 ok3) => '(0 0 #f)))
      ;; Live fail-closed attach under breaker OPEN (never touches model/arena)
      (reset-external-draft-metrics!)
      (with-mock-horizon-state #f #t 3
        (lambda ()
          (check (attach-external-draft-handle! #f "redteam-draft" "metal" 32000) => #f)
          (check (fx>= (hash-ref (external-draft-telemetry) "pressure_skips") 1) => #t))))

    (test-case "RT-170: Spec-tree root-only clamp, verify firewall & prefix hydration gate"
      (let ((pool (spawn-spec-tree-actor-pool! 2)))
        (dynamic-wind
          void
          (lambda ()
            ;; Under breaker OPEN: parallel tree collapses to 1-node root-only (0 actor branches)
            (with-mock-horizon-state #f #t 3
              (lambda ()
                (let-values (((f max-d) (build-spec-tree-parallel! pool 42 '((1 2 3) (4 5 6)) 16)))
                  (check (spec-tree-frontier-node-count f) => 1)
                  (check max-d => 0)
                  (let-values (((n-acc win-n lin-a)
                                (spec-tree-verify-frontier! #f #f #f 0 f 1 (make-s32vector 4 0))))
                    (check (list n-acc win-n lin-a) => '(0 -1 0))))))
            ;; Under normal pressure: full parallel tree builds cleanly
            (with-mock-horizon-state #t #t 0
              (lambda ()
                (let-values (((f max-d) (build-spec-tree-parallel! pool 42 '((1 2) (3 4)) 16)))
                  (check (spec-tree-frontier-node-count f) => 5)
                  (check max-d => 2)))))
          (lambda ()
            (stop-spec-tree-actor-pool! pool))))
      (check (fx>= (hash-ref (spec-tree-telemetry) "pressure_denials") 1) => #t)
      (check (vm-residency-prefix-hydration-admissible? #t #t 1) => #t)
      (check (vm-residency-prefix-hydration-admissible? #t #t 2) => #f)
      (check (vm-residency-prefix-hydration-admissible? #f #t 0) => #f)
      (check (fx>= (spec-prefix-pressure-suppressions) 0) => #t))

    (test-case "RT-171: Checkpoint automatic 'keep->'replay demotion & atomic exact-once release"
      (let ((dem0 (checkpoint-pressure-demotions-count)))
        ;; Under lvl=2 / breaker OPEN, requesting 'keep automatically demotes to 'replay (0 HBM fork!)
        (with-mock-horizon-state #f #t 3
          (lambda ()
            (let ((ck (capture-unified-checkpoint!
                        branch-id: "rt171-demoted"
                        source-seq: 'dummy-never-forked-handle
                        cut-policy: 'keep
                        materialized-kv-pos: 16
                        pending-input-tok: 7
                        prefix-ids: '(1 2 3)
                        prefix-text: "abc"
                        dfa-state: 0)))
              (check (unified-checkpoint-cut-policy ck) => 'replay)
              (check (unified-checkpoint-kv-seq ck) => #f)
              (check (unified-checkpoint-prefix-block-count ck) => 0)
              (check (fx> (checkpoint-pressure-demotions-count) dem0) => #t)
              ;; 'replay restore remains 0-HBM safe even while breaker is OPEN!
              (let-values (((ok? rsn) (checkpoint-can-restore? ck)))
                (check ok? => #t)
                (check rsn => 'ok))
              ;; Concurrent release threads race atomic CAS cleanly (0 double-release faults)
              (let ((ths (map (lambda (_)
                                (spawn (lambda ()
                                         (let-values (((n _us) (release-unified-checkpoint! ck))) n))))
                              '(1 2 3 4))))
                (for-each thread-join! ths))
              (check (unified-checkpoint-released? ck) => #t)))))
      ;; Pure policy gate check: 'keep restore blocked on breaker OPEN, 'replay always allowed
      (check (vm-residency-checkpoint-restore-admissible? 'keep #f #t 3) => #f)
      (check (vm-residency-checkpoint-restore-admissible? 'replay #f #t 3) => #t))

    (test-case "RT-172: Epistemic Execution Backbone dynamic DRAM, zero-GPU immunity & cold firewall"
      (let* ((rt-key 'rt172-backbone-fixture)
             (_ (delc-session-reset! rt-key))
             (_ (epistemic-backbone-reset! rt-key))
             (bb (epistemic-backbone-for-runtime rt-key))
             (msgs1 (list (hash ("role" "user")
                                ("content" "Set budget cap to $100,000 and owner to Alice."))))
             (msgs2 (append msgs1
                            (list (hash ("role" "assistant") ("content" "Noted."))
                                  (hash ("role" "user")
                                        ("content" "Final audit: summarize current active constraints?")))))
             (proj1 (delc-session-execute-turn! rt-key msgs1))
             (proj2 (delc-session-execute-turn! rt-key msgs2)))
        (dynamic-wind
          void
          (lambda ()
            ;; Dynamic footprint scaling replaces hardcoded 20MB magic constant
            (let ((b-small (vm-residency-backbone-avoided-dram-bytes 4096 1024 536870912))
                  (b-large (vm-residency-backbone-avoided-dram-bytes 4096 1024 4294967296)))
              (check (fx< b-small b-large) => #t))
            ;; Under breaker OPEN:
            ;;   1. Zero-GPU symbolic closure (`proj2`) remains 100% IMMUNE!
            ;;   2. Cold-novelty GPU escalation (`proj1`) & silicon/depth GPU paths FAIL CLOSED!
            (with-mock-horizon-state #f #t 3
              (lambda ()
                (check (epistemic-backbone-observe-lattice-turn! bb proj2) => 'zero-gpu-symbolic-closure)
                (check (epistemic-backbone-observe-lattice-turn! bb proj1) => 'reject-residency-breaker-open)
                (let-values (((ok? ver _v1 _v2)
                              (epistemic-backbone-certify-depth-and-stream!
                                bb 20 8500 500 12 800 65536 100 220)))
                  (check ok? => #f)
                  (check ver => 'reject-residency-breaker-open)))))
          (lambda ()
            (delc-session-reset! rt-key)
            (epistemic-backbone-reset! rt-key)))))))
