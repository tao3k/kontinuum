;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-Thirteen Ceiling XXX Closed-Loop Verification Suite:
;;;   1. Hygienic `Std.Testing` POO `define-algorithm-spec` PBT + Complexity + Bench
;;;      for Engine #28 (`+turn-quiescent-config-governor`).
;;;   2. Live Shadow-Isolated Pareto Evolution & Base-Gen CAS Conflict Test (`M22b`)
;;;      against `Runtime.config` (`dynamic-config.ss` + `config-evolution.ss`).
;;;   3. Live 9-Plane Coordinator & Zero-GC Pillar-1 Telemetry Slab Serving Spine
;;;      Integration Test (`M22a` + `M22c` + `M22d`).

(import :std/test
        (only-in :clan/poo/object .o .@ .call)
        (only-in :clan/poo/type element?)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/std/algorithms/turn-quiescent-config-governor
        :tao3k/kontinuum/runtime/config/dynamic-config
        :tao3k/kontinuum/runtime/config/config-evolution
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine)

(export turn-quiescent-fence-pbt-test
        std-wave-thirteen-turn-quiescent-config-pbt-test)

(define-algorithm-spec TurnQuiescentConfigFenceSpec. [AlgorithmVerificationSpec.]
  (engine: TurnQuiescentConfigEngine.)
  (feature: 'turn-quiescent-config-governor)
  (zero-ulp?: #t)
  (properties
    (property "watermark-shrink-never-orphans-pinned-gdn-slots" (spec)
      (trials: 160)
      (seed: 13001)
      ((cap (gen-fixnum-range 4 16))
       (hi-slot (gen-fixnum-range 2 15))
       (new-lim (gen-fixnum-range 1 8)))
      (let* ((f  (turn-config-fence-create cap #t +TQCE-PROJ-DFA+))
             (sl (fxremainder hi-slot cap)))
        (turn-config-fence-alloc-gdn-slot! f sl)
        (turn-config-fence-apply-reload! f #t +TQCE-PROJ-DECISION-HEAD+ new-lim)
        (let* ((eff-lim (turn-config-fence-soft-limit f))
               (msk     (turn-config-fence-pinned-mask f))
               (still-pinned? (not (fx= (fxand msk (fxarithmetic-shift-left 1 sl)) 0)))
               (draining      (turn-config-fence-draining-pinned-count f))
               (exp-drain     (if (fx>= sl eff-lim) 1 0))
               ;; Attempting to allocate at or above soft-limit MUST fail-closed
               (reject-hi?    (not (turn-config-fence-alloc-gdn-slot! f eff-lim)))
               (rel-ok?       (turn-config-fence-release-gdn-slot! f sl)))
          (and still-pinned?
               (fx= draining exp-drain)
               reject-hi?
               rel-ok?
               (fx= (turn-config-fence-draining-pinned-count f) 0)
               (turn-config-fence-safe? f)))))

    (property "mid-turn-reload-defers-until-quiescent-close" (spec)
      (trials: 160)
      (seed: 13002)
      ((tool-bit (gen-fixnum-range 0 15))
       (new-proj (gen-fixnum-range 0 3))
       (new-lim  (gen-fixnum-range 1 8)))
      (let ((f (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)))
        (turn-config-fence-open-turn! f)
        (turn-config-fence-stage-tool! f tool-bit)
        (let* ((r-st       (turn-config-fence-apply-reload! f #f new-proj new-lim))
               (mid-pin-ok (and (eq? r-st 'deferred)
                                (fx= (turn-config-fence-pinned-gen f) 1)
                                (fx= (turn-config-fence-active-gen f) 1)
                                (turn-config-fence-pinned-thinking? f)
                                (turn-config-fence-pending? f)))
               ;; Closing turn while `<think>` still open MUST fail-closed
               (early-blk? (not (turn-config-fence-close-turn! f)))
               (_cth       (turn-config-fence-close-think! f))
               (closed?    (turn-config-fence-close-turn! f)))
          (and mid-pin-ok
               early-blk?
               closed?
               (fx= (turn-config-fence-active-gen f) 2)
               (not (turn-config-fence-active-thinking? f))
               (fx= (turn-config-fence-active-proj-mode f) new-proj)
               (fx= (turn-config-fence-soft-limit f) new-lim)
               (not (turn-config-fence-pending? f))
               (turn-config-fence-safe? f)))))

    (property "shadow-cas-rejects-unsafe-and-stale-base-gen" (spec)
      (trials: 160)
      (seed: 13003)
      ((jit (gen-fixnum-range 0 30))
       (ver-int (gen-fixnum-range 0 1))
       (op-race-int (gen-fixnum-range 0 1)))
      (let* ((f     (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+))
             (ver?  (fx= ver-int 1))
             (race? (fx= op-race-int 1))
             (_bg   (turn-config-fence-begin-shadow! f ver? jit #t)))
        (when race?
          (turn-config-fence-apply-reload! f #t +TQCE-PROJ-TOOL-BOUNDARY+ 6))
        (let* ((gen-before (turn-config-fence-active-gen f))
               (res        (turn-config-fence-finalize-shadow! f #f +TQCE-PROJ-DECISION-HEAD+ 3)))
          (cond
            (race?
             (and (eq? res 'stale-base-gen-conflict)
                  (fx= (turn-config-fence-active-gen f) gen-before)
                  (turn-config-fence-safe? f)))
            ((or (not ver?) (fx> jit +TQCE-MAX-HOST-JITTER-PCT+))
             (and (eq? res 'rejected-unsafe)
                  (fx= (turn-config-fence-active-gen f) gen-before)
                  (turn-config-fence-safe? f)))
            (else
             (and (eq? res 'applied)
                  (fx= (turn-config-fence-active-gen f) (fx+ gen-before 1))
                  (fx= (turn-config-fence-soft-limit f) 3)
                  (turn-config-fence-safe? f)))))))

    (property "midturn-operator-reload-blocks-stale-shadow-cas" (spec)
      (trials: 160)
      (seed: 13004)
      ((op-proj (gen-fixnum-range 0 3))
       (op-lim  (gen-fixnum-range 1 8))
       (sh-proj (gen-fixnum-range 0 3))
       (sh-lim  (gen-fixnum-range 1 8)))
      (let* ((f (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+))
             (_ (turn-config-fence-open-turn! f))
             (bg (turn-config-fence-begin-shadow! f #t 5 #t))
             (op-res (turn-config-fence-apply-reload! f #f op-proj op-lim))
             (eff-after-op (turn-config-fence-effective-gen f))
             (sh-res (turn-config-fence-finalize-shadow! f #t sh-proj sh-lim)))
        (turn-config-fence-close-think! f)
        (let ((closed? (turn-config-fence-close-turn! f)))
          (and (fx= bg 1)
               (eq? op-res 'deferred)
               (fx= eff-after-op 2)
               (eq? sh-res 'stale-base-gen-conflict)
               closed?
               (fx= (turn-config-fence-active-gen f) 2)
               (not (turn-config-fence-active-thinking? f))
               (fx= (turn-config-fence-active-proj-mode f) op-proj)
               (fx= (turn-config-fence-soft-limit f) op-lim)
               (turn-config-fence-safe? f))))))
  (complexity
    (complexity-law "config-fence-reload-const-time-across-history" (spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((f (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+)))
          (let lp ((i 0))
            (when (fx< i n)
              (turn-config-fence-apply-reload! f #t +TQCE-PROJ-DFA+ 8)
              (lp (fx+ i 1))))
          f))
      (op: (f _n)
        (turn-config-fence-apply-reload! f #t +TQCE-PROJ-DECISION-HEAD+ 4))))
  (benchmarks
    (benchmark "turn-config-fence-reload-hot" (spec)
      (iters: 80000)
      (samples: 5)
      (max-us-per-op: 50.0)
      (setup: () (turn-config-fence-create 8 #t +TQCE-PROJ-DFA+))
      (op: (f)
        (turn-config-fence-apply-reload! f #t +TQCE-PROJ-DECISION-HEAD+ 4)))))

(define-algorithm-test-suite turn-quiescent-fence-pbt-test
  "Std.Algorithms Engine #28 TurnQuiescentConfigFence Spec"
  TurnQuiescentConfigFenceSpec.)

(def std-wave-thirteen-turn-quiescent-config-pbt-test
  (test-suite "Wave-Thirteen Ceiling XXX Turn-Quiescent Config, Shadow Evolution & Zero-GC Telemetry"

    (test-case "Engine #28 AlgorithmContract & self-check pass"
      (check (element? AlgorithmContract TurnQuiescentConfigEngine.) => #t)
      (check (.call TurnQuiescentConfigEngine. run-self-check) => #t))

    (test-case "M22b: Shadow-isolated Runtime.config Evolution never leaks unverified trial & detects concurrent operator CAS race"
      (let* ((rt  (make-dynamic-config-runtime))
             (drv (make-config-evolution-driver rt))
             (gen-init (dynamic-config-active-gen rt 'serving))
             (share-init  (.@ (dynamic-config-active-proto rt 'serving) host-share-pct))
             (seen-live-during-bad-trial #f))
        ;; 1. High-jitter stuttering candidate: live head MUST stay untouched DURING trial!
        (let-values (((st g _msg)
                      (config-evo-trial-candidate!
                        drv 'serving 'chat-case "{\"host-share-pct\": 95}" #f
                        (lambda (sh-gen sh-proto _sh-desc)
                          (set! seen-live-during-bad-trial
                                (cons (dynamic-config-active-gen rt 'serving)
                                      (.@ (dynamic-config-active-proto rt 'serving) host-share-pct)))
                          ;; Verify shadow prototype sees 95 while live head stays untouched
                          (check (.@ sh-proto host-share-pct) => 95)
                          (values #t 24 9000 500 2048)))))
          (check st => 'stutter-rolled-back)
          (check g => gen-init)
          (check seen-live-during-bad-trial => (cons gen-init share-init))
          (check (dynamic-config-active-gen rt 'serving) => gen-init)
          (check (.@ (dynamic-config-active-proto rt 'serving) host-share-pct) => share-init))
        ;; 2. Concurrent operator reload during trial MUST trigger CAS `stale-base-gen-conflict`
        (let-values (((st g _msg)
                      (config-evo-trial-candidate!
                        drv 'serving 'chat-case "{\"host-share-pct\": 60}" #f
                        (lambda (_sh-gen _sh-proto _sh-desc)
                          ;; Simulate operator live reload mid-trial
                          (dynamic-config-reload-json! rt 'serving "{\"host-share-pct\": 55}")
                          (values #t 6 9500 400 2048)))))
          (check st => 'stale-base-gen-conflict)
          (check g => (fx+ gen-init 1))
          ;; Operator's 55 MUST remain intact (zero rollback corruption!)
          (check (.@ (dynamic-config-active-proto rt 'serving) host-share-pct) => 55))
        ;; 3. Clean verified smooth Pareto winner promotes cleanly via CAS
        (let-values (((st g _json)
                      (config-evo-trial-candidate!
                        drv 'serving 'chat-case "{\"host-share-pct\": 65}" #f
                        (lambda (_sh-gen sh-proto _sh-desc)
                          (check (.@ sh-proto host-share-pct) => 65)
                          (values #t 7 9800 350 2048)))))
          (check st => 'promoted)
          (check g => (fx+ gen-init 2))
          (check (.@ (dynamic-config-active-proto rt 'serving) host-share-pct) => 65))
        (let ((sm (config-evo-summary drv)))
          (check (cdr (assq 'stale-base-gen-conflicts sm)) => 1)
          (check (cdr (assq 'unverified-trial-traffic-leaks sm)) => 0))))

    (test-case "M22a+M22c+M22d: Live 9-Plane Coordinator & Zero-GC Pillar-1 Serving Plane Closure"
      (let* ((rt (make-lh-resumable-runtime))
             (sp (epistemic-serving-plane-create "w13-test" "/tmp/kont-w13-unused" "m" "g" "a" 64))
             (fw (make-u64vector 5 0)))
        ;; 9-plane coordinator M22a + M22c
        (check (lh-rt-alloc-gdn-slot! rt 6) => #t)
        (check (lh-rt-open-turn! rt) => #t)
        (check (lh-rt-hot-reload-config! rt #f +TQCE-PROJ-DECISION-HEAD+ 4) => 'deferred)
        (check (lh-rt-close-turn! rt) => #f) ;; blocked while <think> open
        (check (lh-rt-close-think! rt) => #t)
        (check (lh-rt-close-turn! rt) => #t)
        (let ((sm (lh-rt-summary rt)))
          (check (cdr (assq 'config-fence-safe? sm)) => #t)
          (check (cdr (assq 'config-live-gen sm)) => 2)
          (check (cdr (assq 'config-gdn-soft-limit sm)) => 4)
          (check (cdr (assq 'config-gdn-draining-pinned sm)) => 1))
        (check (lh-rt-release-gdn-slot! rt 6) => #t)
        ;; Serving plane Pillar-1 telemetry slab + graduated zero-mutex fast path
        (epistemic-serving-plane-boot! sp 1)
        (let* ((eva (.o (split-merkle-spine := 777)
                        (choice-context := 13)
                        (intent-schema := 5)
                        (invariant-mask := #b1111)
                        (fwht-lanes := fw)
                        (legal-choices := 1)
                        (intent-open? := #f)))
               (emmu (epistemic-serving-plane-emmu sp)))
          (.call emmu install-l0! 2 eva (lambda (x) (fx+ x 1)) #f 16 101 202)
          ;; 3 probationary hits graduate slot 2
          (do ((i 0 (fx+ i 1))) ((fx>= i 4))
            (check (epistemic-serving-plane-handle-fast-val! sp 777 13 5 #b1111 fw #f 41) => 42))
          ;; Turn-quiescent config reload on serving plane
          (check (epistemic-serving-plane-open-turn! sp) => #t)
          (check (epistemic-serving-plane-hot-reload-config! sp #f +TQCE-PROJ-DECISION-HEAD+ 3) => 'deferred)
          (check (epistemic-serving-plane-close-think! sp) => #t)
          (check (epistemic-serving-plane-close-turn! sp) => #t)
          (let ((m (epistemic-serving-plane-metrics sp 1.0)))
            (check (.@ m total-reqs) => 4)
            (check (.@ m silent-steps) => 4)
            (check (.@ m config-fence-safe?) => #t)
            (check (.@ m config-live-gen) => 2)
            (check (.@ m config-soft-limit) => 3)))))))
