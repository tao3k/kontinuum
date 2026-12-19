;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Component-Scoped Conformance & Adversarial Attack Suite for
;;; `Runtime.DynamicalStability` (`ADS-1..ADS-9` & `RED-NEG-ADS-1..15`).
;;;
;;; Verifies 1-to-1 correspondence between the live pure-POO Gerbil Scheme
;;; runtime module and Lean 4 `AbliteratedDynamicalStabilityAndDampingSafety.lean`.

(import :std/test
        (only-in :clan/poo/object .o .@ .def)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/algorithms/suffix-automaton
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-gdn-wy
        :tao3k/kontinuum/kernel/tile-pipeline/features/graph-ast/hc-ssm-gdn-ser
        :tao3k/kontinuum/runtime/dynamical-stability/types
        :tao3k/kontinuum/runtime/dynamical-stability/objects
        :tao3k/kontinuum/runtime/dynamical-stability/interface
        :tao3k/kontinuum/runtime/dynamical-stability/features/budget-envelope/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/phase-governor/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/speculative-loop-veto/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/novelty-conservation/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/scoped-endorser/objects
        :tao3k/kontinuum/runtime/dynamical-stability/features/wavefront-bridge/objects)

(export dynamical-stability-test)

(def (%tree-contains-sym? tree sym)
  (cond
    ((eq? tree sym) #t)
    ((pair? tree) (or (%tree-contains-sym? (car tree) sym)
                      (%tree-contains-sym? (cdr tree) sym)))
    (else #f)))

(def (%make-custom-budget
       rho-min:    (rho-min 64)
       rho-max:    (rho-max 992)
       eps-floor:  (eps-floor 1)
       gain-cap:   (gain-cap 64)
       max-obs:    (max-obs 2)
       loop-ratio: (loop-ratio 45)
       min-run:    (min-run 2)
       tail-win:   (tail-win 16)
       max-esc:    (max-esc 3)
       max-per:    (max-per 3)
       max-steps:  (max-steps 64)
       db-floor:   (db-floor 32))
  (make-dynamic-stability-budget
    'test-budget rho-min rho-max eps-floor gain-cap
    max-obs loop-ratio min-run tail-win max-esc max-per max-steps db-floor))

(def dynamical-stability-test
  (test-suite "Runtime.DynamicalStability (ADS-1..ADS-9 & RED-NEG-ADS-1..15)"

    (test-case "ADS-8 & RED-NEG-ADS-15: JSON Prototype default & fail-closed dynamic budget lattice"
      (let ((def-b (proto->dynamic-stability-budget DynamicStabilityBudget.)))
        (check (admissible-dynamic-stability-budget? def-b) => #t)
        (check (dynamic-stability-budget-policy-id def-b) => 'dynamical-stability-default)
        (check (< (dynamic-stability-budget-rho-max-q10 def-b) 1024) => #t)
        (check (> (dynamic-stability-budget-post-norm-eps-floor def-b) 0) => #t)
        ;; Valid dynamic update succeeds atomically
        (let ((tight (%make-custom-budget rho-max: 960 max-esc: 4)))
          (let-values (((next-b applied?) (apply-dynamic-stability-budget def-b tight)))
            (check applied? => #t)
            (check (dynamic-stability-budget-rho-max-q10 next-b) => 960)
            (check (dynamic-stability-budget-max-escapes next-b) => 4)))
        ;; RED-NEG-ADS-15: out-of-envelope configs fail closed and preserve certified budget!
        (for-each
          (lambda (bad-b)
            (check (admissible-dynamic-stability-budget? bad-b) => #f)
            (let-values (((next-b applied?) (apply-dynamic-stability-budget def-b bad-b)))
              (check applied? => #f)
              (check (equal? next-b def-b) => #t)))
          (list (%make-custom-budget rho-max: 1024)       ;; undamped standing wave
                (%make-custom-budget rho-min: 0)          ;; single-step amnesia
                (%make-custom-budget rho-min: 995 rho-max: 992) ;; inverted band
                (%make-custom-budget eps-floor: 0)        ;; Post-Norm variance floor = 0
                (%make-custom-budget loop-ratio: 0)       ;; disables detector
                (%make-custom-budget loop-ratio: 100)     ;; false triggers all steps
                (%make-custom-budget max-obs: 100)        ;; unbounded observer overhead
                (%make-custom-budget max-esc: 0)          ;; zero escape budget
                (%make-custom-budget max-per: 0)          ;; zero period breaker
                (%make-custom-budget max-steps: 0)        ;; zero step ceiling
                (%make-custom-budget db-floor: 0)))))     ;; unfloored EMA calibration

    (test-case "ADS-1a..1d & RED-NEG-ADS-1/2/13: Two-sided GDN contraction, Post-Norm floor & kernel AST"
      (let ((b (%make-custom-budget rho-min: 64 rho-max: 992 eps-floor: 2 gain-cap: 64)))
        ;; ADS-1a/1b: strict contraction decays standing-wave energy
        (check (< (gdn-energy-step 992 1 1000) 1000) => #t)
        (check (< (gdn-energy-step 992 64 1000) 200) => #t)
        ;; RED-NEG-ADS-1: rho = 1024 preserves undamped standing wave forever
        (check (gdn-energy-step 1024 100 1000) => 1000)
        ;; RED-NEG-ADS-13: rho = 0 annihilates memory in 1 step
        (check (gdn-energy-step 0 1 1000) => 0)
        ;; ADS-1d: two-sided band check + strict negative log-decay ceil
        (check (gdn-two-sided-band-valid? b 512) => #t)
        (check (gdn-two-sided-band-valid? b 32) => #f)
        (check (gdn-two-sided-band-valid? b 1024) => #f)
        (check (< (gdn-rho-q10->log-decay-ceil 992) 0.0) => #t)
        ;; ADS-1c & RED-NEG-ADS-2: Post-Norm variance floor bounds gain even at s2 = 0
        (check (postnorm-rms-gain-bounded? b 128 0) => #t)
        (check (postnorm-rms-gain-bounded? b 128 500) => #t)
        (check (postnorm-rms-gain-bounded? b 129 0) => #f)
        ;; Kernel AST hygiene: both WY and SER GDN emitters now clamp log-decay two-sided!
        (check (%tree-contains-sym? (emit-hc-ssm-gdn-wy-ast) 'clamp) => #t)
        (check (%tree-contains-sym? (emit-hc-ssm-gdn-ser-ast) 'clamp) => #t)))

    (test-case "ADS-2a..2c & RED-NEG-ADS-3/4/12: Zero-extra-wave observer, scale-invariant recurrence & frozen EMA"
      ;; ADS-2a & RED-NEG-ADS-4: extra forward wave halves throughput universally
      (let ((bw 200000000000) (w-act 2000000000))
        (check (observer-within-budget? w-act 528 0 0 2) => #t)
        (check (observer-within-budget? w-act 528 1 0 2) => #f)
        (check (observer-within-budget? w-act 528 0 1 2) => #f)
        (check (<= (* 2 (observed-tps bw w-act 1 528)) (quotient bw w-act)) => #t)
        (check (> (observed-tps bw w-act 0 528) (observed-tps bw w-act 1 0)) => #t))
      ;; ADS-2b & RED-NEG-ADS-3: scale invariance across arbitrary s > 0, no anisotropic false positive
      (for-each
        (lambda (s)
          (check (centered-relative-recurrence? (* s 30) (* s 100) 45) => #t)
          (check (centered-relative-recurrence? (* s 100) (* s 100) 45) => #f))
        '(1 2 7 13))
      ;; ADS-2c & RED-NEG-ADS-12: healthy-only frozen calibration resists 100 steps of dObs = 0
      (let ((db 128) (flr 32))
        (let lp ((k 0) (cur db))
          (if (< k 100)
            (lp (+ k 1) (update-calibration-baseline #f cur 0 flr))
            (begin
              (check cur => 128)
              (check (>= cur flr) => #t))))
        ;; Even if healthy steps dip low, floor is strictly respected
        (let lp ((k 0) (cur db))
          (if (< k 100)
            (lp (+ k 1) (update-calibration-baseline #t cur 0 flr))
            (check cur => flr))))
      ;; Rolling 256-bit spectral signature ring
      (let ((ring (create-centered-spectral-ring 4)))
        (let-values (((d0 s0) (centered-spectral-ring-observe! ring 10 #xAAAA #xBBBB #xCCCC #xDDDD)))
          (check d0 => 256)
          (check s0 => 10))
        (let-values (((d1 s1) (centered-spectral-ring-observe! ring 11 #x5555 #x4444 #x3333 #x2222)))
          (check (> d1 0) => #t)
          (check s1 => 10))
        ;; Exact recurrence of step 10 detected with Hamming distance 0 and origin = 10
        (let-values (((d2 s2) (centered-spectral-ring-observe! ring 12 #xAAAA #xBBBB #xCCCC #xDDDD)))
          (check d2 => 0)
          (check s2 => 10))))

    (test-case "ADS-3 & RED-NEG-ADS-5: Open-world stratified POO novelty conservation"
      (let* ((b   (%make-custom-budget min-run: 2 tail-win: 4))
             (pol StratifiedNoveltyPolicy.)
             (nov (.@ pol novelty-q10))
             (eff (.@ pol effective-utility)))
        ;; ADS-3a: All anchor/fact/tool strata hold immutable 1024/1024 utility
        (for-each
          (lambda (s)
            (check (nov s 99 2 0) => 1024)
            (check (eff 5000 s 99 2 0) => 5000))
          '(prompt-anchor system-anchor repo-fact tool-evidence unregistered-future-anchor))
        ;; ADS-3b: Generated/think strata hold 1024 on healthy runs, attenuate periodic clones
        (check (nov 'generated-tail 1 2 64) => 1024)
        (check (nov 'generated-tail 2 2 64) => 64)
        (check (< (eff 5000 'generated-tail 2 2 64) 5000) => #t)
        (check (< (eff 5000 'think-scratchpad 3 2 128) 5000) => #t)
        ;; Open-world N >= 1 extensibility: dynamically register a brand-new stratum via POO!
        (let* ((custom-stratum (.o (stratum-kind := 'half-floor-sediment)
                                   (immutable? := #f)
                                   (novelty-q10 :=
                                     (lambda (run-len min-run tail-nov)
                                       (if (< run-len min-run) 1024 (max 512 tail-nov))))))
               (pol2 ((.@ pol register-stratum) 'repo-sediment custom-stratum)))
          (check ((.@ pol2 novelty-q10) 'repo-sediment 5 2 0) => 512)
          (check ((.@ pol2 effective-utility) 4000 'repo-sediment 5 2 0) => 2000))
        ;; O(W_rec) rolling tail comparator ignores identical block outside rolling window
        (let ((sigs (make-u64vector 10 0)))
          (u64vector-set! sigs 2 #x123456789ABCDEF0)  ;; outside window for idx=8 (window=4 -> [4..7])
          (u64vector-set! sigs 4 #xFFFFFFFFFFFFFFFF)
          (u64vector-set! sigs 5 #xFFFFFFFFFFFFFFFF)
          (u64vector-set! sigs 6 #xFFFFFFFFFFFFFFFF)
          (u64vector-set! sigs 7 #xFFFFFFFFFFFFFFFF)
          (u64vector-set! sigs 8 #x123456789ABCDEF0)
          (check (> (compute-rolling-tail-novelty-q10 sigs 2 8 4) 0) => #t)
          ;; Identical clone inside rolling window [4..7] yields novelty 0
          (u64vector-set! sigs 7 #x123456789ABCDEF0)
          (check (compute-rolling-tail-novelty-q10 sigs 2 8 4) => 0))))

    (test-case "ADS-4 & ADS-5 (RED-NEG-ADS-6/7/8/9/14): Egress safety, dual epoch, well-founded termination & closure"
      (let* ((b      (%make-custom-budget max-esc: 3 max-per: 3 max-steps: 50))
             (rb-log '())
             (sm-log '())
             (br     (create-stability-wavefront-bridge
                       budget: b
                       initial-cursor: 10
                       rollback-port!:  (lambda (t0) (set! rb-log (cons t0 rb-log)))
                       span-mask-port!: (lambda (pos) (set! sm-log (cons pos sm-log))))))
        ;; Advance 4 healthy steps -> cursor 14, egress still 10
        (let ((healthy-ev (make-stability-step-evidence #f #f #f #f #t 0 10 #t)))
          (for-each
            (lambda (_)
              (let* ((m-before (stability-termination-measure b (stability-wavefront-bridge-state br)))
                     (rcpt     (stability-bridge-step-wave! br healthy-ev d-obs: 120 raw-draft-len: 4)))
                (check (stability-wave-receipt-regime rcpt) => 'healthy-zero-ulp-continue)
                (check (stability-wave-receipt-admitted-draft-len rcpt) => 4)
                (check (stability-wave-receipt-extra-forward-waves rcpt) => 0)
                (check (stability-wave-receipt-cpu-layer-syncs rcpt) => 0)
                (check (stability-wave-receipt-head-kernel-forks rcpt) => 0)
                (check (stability-wave-receipt-invariant-ok? rcpt) => #t)
                (check (< (stability-wave-receipt-termination-measure rcpt) m-before) => #t)))
            '(1 2 3 4)))
        ;; Flush egress to 12
        (check (stability-bridge-advance-egress! br 12) => 12)
        ;; Case 1: t0 = 13 >= committedEgress(12) & hasMatchingGdnSnap -> atomic dual KV+GDN rollback
        (let* ((ev-rb (make-stability-step-evidence #f #f #t #t #f 1 13 #t))
               (rcpt  (stability-bridge-step-wave! br ev-rb d-obs: 10 raw-draft-len: 4)))
          (check (stability-wave-receipt-regime rcpt) => 'rollback-excise-and-ban)
          (check (stability-wave-receipt-rollback-t0 rcpt) => 13)
          (check (stability-wave-receipt-admitted-draft-len rcpt) => 0)
          (check rb-log => '(13))
          (check (stability-governor-state-kv-epoch (stability-wavefront-bridge-state br)) => 13)
          (check (stability-governor-state-gdn-epoch (stability-wavefront-bridge-state br)) => 13))
        ;; Case 2 (RED-NEG-ADS-6 & RED-NEG-ADS-8): t0 = 10 < committedEgress(12) -> refuse rollback, forward span mask!
        (let* ((ev-sm (make-stability-step-evidence #f #f #t #t #f 1 10 #t))
               (rcpt  (stability-bridge-step-wave! br ev-sm d-obs: 8 raw-draft-len: 4)))
          (check (stability-wave-receipt-regime rcpt) => 'forward-span-mask-and-ban)
          (check (stability-wave-receipt-rollback-t0 rcpt) => -1)
          (check (stability-wave-receipt-head-kernel-forks rcpt) => 0)
          (check sm-log => '(13))
          (check (stability-governor-state-cursor-pos (stability-wavefront-bridge-state br)) => 13))
        ;; Case 3 (RED-NEG-ADS-7): Exhaust remaining escape budget -> guaranteed termination (no livelock!)
        (let ((ev-loop (make-stability-step-evidence #f #f #t #t #f 1 10 #t)))
          ;; Escape #3
          (let ((r3 (stability-bridge-step-wave! br ev-loop d-obs: 5)))
            (check (stability-wave-receipt-regime r3) => 'forward-span-mask-and-ban))
          ;; Escape #4 exceeds max-escapes=3 -> clean-stop-with-closure + deterministic closure trailer!
          (let ((r4 (stability-bridge-step-wave! br ev-loop d-obs: 5 open-delim-stack: '(#\( #\[ #\{))))
            (check (stability-wave-receipt-regime r4) => 'clean-stop-with-closure)
            (check (stability-wave-receipt-closure-trailer r4) => ")]}")
            (check (stability-wave-receipt-extra-forward-waves r4) => 0)
            (check (stability-governor-state-stopped? (stability-wavefront-bridge-state br)) => #t)))
        ;; RED-NEG-ADS-9 & ADS-5b: AST-advancing boilerplate loop & unclosed-span loop BOTH halted by Tier-B
        (let* ((st0 (make-initial-governor-state b 0))
               (ev-boiler   (make-stability-step-evidence #f #f #t #t #t 3 0 #t))
               (ev-unclosed (make-stability-step-evidence #f #t #t #f #f 3 0 #f)))
          (let-values (((r-b _t1) (classify-stability-regime b st0 ev-boiler))
                       ((r-u _t2) (classify-stability-regime b st0 ev-unclosed)))
            (check r-b => 'clean-stop-with-closure)
            (check r-u => 'clean-stop-with-closure))
          (check (synthesize-structural-closure-trailer '(fence #\{)) => "\n```}"))))

    (test-case "ADS-6 & RED-NEG-ADS-10: Domain-scoped proposer != endorser separation"
      ;; Verifiable claim requires independent endorser AND 0 open defeaters
      (check (scoped-epistemic-admit? 'verifiable-claim 'gemma 'lean-verifier 0) => #t)
      (check (scoped-epistemic-admit? 'verifiable-claim 'gemma 'gemma 0) => #f)
      (check (scoped-epistemic-admit? 'verifiable-claim 'gemma 'lean-verifier 1) => #f)
      ;; Open prose NEVER suffers endorser veto (zero false censorship!)
      (check (scoped-epistemic-admit? 'open-prose 'gemma 'gemma 5) => #t)
      ;; Unknown domain fails closed
      (check (scoped-epistemic-admit? 'unknown-domain 'gemma 'lean-verifier 0) => #f))

    (test-case "ADS-7 & RED-NEG-ADS-11: POO-decorated real SuffixTreeDrafter veto & B>1 partial-wave truncation"
      (let* ((sd      ((.@ AntiLoopSuffixDrafter. create) 2 6 256))
             (out-lin (make-s32vector 8 0))
             (out-tok (make-s32vector 16 0))
             (out-par (make-s32vector 16 0))
             ;; Ingest a sequence containing a healthy repeated pattern [10 20 30 40 50] then [10 20]
             (healthy-seq '(1 2 10 20 30 40 50 99 100 10 20)))
        ((.@ AntiLoopSuffixDrafter. ingest-list!) sd healthy-seq)
        ;; Healthy step (`periodic-draft-span? = #f`): real SuffixTreeDrafter proposes > 0 tokens!
        (let ((n-lin ((.@ AntiLoopSuffixDrafter. propose-into-guarded!) sd 4 out-lin #f))
              (n-tri ((.@ AntiLoopSuffixDrafter. propose-tree-guarded) sd 20 8 2 out-tok out-par #f)))
          (check (> n-lin 0) => #t)
          (check (> n-tri 1) => #t)
          (check (info-bearing-accepted-tokens #f n-lin) => n-lin))
        ;; Periodic death-loop tail [7 8 9 7 8 9 7 8 9]: detected in O(W_rec) & VETOED to 0!
        (let ((loop-vec (s32vector 1 2 7 8 9 7 8 9 7 8 9)))
          (check (detect-periodic-token-tail? loop-vec 11 8 3) => #t)
          (check (detect-periodic-token-tail? (s32vector 1 2 3 4 5 6 7 8) 8 8 2) => #f)
          (let ((n-lin ((.@ AntiLoopSuffixDrafter. propose-into-guarded!) sd 4 out-lin #t))
                (n-tri ((.@ AntiLoopSuffixDrafter. propose-tree-guarded) sd 9 8 2 out-tok out-par #t)))
            (check n-lin => 0)
            (check n-tri => 1)
            (check (info-bearing-accepted-tokens #t 8) => 0))))
      ;; ADS-7b: B > 1 partial-wave causal truncation preserves dual epoch & egress
      (let* ((br (create-stability-wavefront-bridge initial-cursor: 20))
             (p1 (stability-bridge-commit-partial-wave! br 3 8))
             (st (stability-wavefront-bridge-state br)))
        (check (partial-wave-commit-plan-valid? p1) => #t)
        (check (partial-wave-commit-plan-committed-tokens p1) => 3)
        (check (stability-governor-state-cursor-pos st) => 23)
        (check (stability-governor-state-kv-epoch st) => 23)
        (check (stability-governor-state-gdn-epoch st) => 23)
        ;; Out-of-bounds halt-offset > wave-batch fails closed!
        (let ((p-bad (stability-bridge-commit-partial-wave! br 9 8)))
          (check (partial-wave-commit-plan-valid? p-bad) => #f))))

    (test-case "ADS-9: Top-level POO C4 EnableDynamicalStability & Yuanxu Scope Contract"
      (let* ((base-session (.o (session-id := 'abliterated-demo)
                               (base-slot  := 42)))
             (mixed        (EnableDynamicalStability base-session)))
        (check (.@ mixed session-id) => 'abliterated-demo)
        (check (.@ mixed base-slot) => 42)
        (check (.@ mixed dynamical-stability-enabled?) => #t)
        (let ((br ((.@ mixed create-stability-bridge) initial-cursor: 5)))
          (check (stability-wavefront-bridge? br) => #t)
          (check (stability-governor-state-cursor-pos (stability-wavefront-bridge-state br)) => 5))
        ;; Yuanxu module scope contract validation
        (check (element? DynamicalStabilityScopeType (.@ (.@ DynamicalStability core) exports)) => #t)))))
