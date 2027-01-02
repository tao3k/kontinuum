;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-12 Verification Suite:
;;;   1. `ToolEffectLedgerSpec.` (Std.Testing POO PBT + O-const complexity + bench)
;;;      — Ceiling XXV (Defect M10) + Defect M18b irreversible/compensable rewind floor
;;;   2. `CausalHandoffFirewallSpec.` (Std.Testing POO PBT + O-const complexity + bench)
;;;      — Ceiling XXVI (Defect M11) + Defect M16/M18a ghost/compensated/unclosed-think gate
;;;   3. 8-Plane Live Closed-Loop Integration:
;;;      - `Reasoning.lineage` `long-horizon-resumable-coordinator` (Ceilings XIX-XXVI + M6-M11 + M16 + M18)
;;;      - `Reasoning.temporal-causality` `think-stream` x `ToolEffectLedger.` (M10 x M15 x M16 x M18)
;;;      - `Server.epistemic-plane` `short-circuit-serving` + zero-alloc `epistemic-serving-plane-handle-fast!`

(import :std/test
        (only-in :clan/poo/object .@ .call)
        :tao3k/kontinuum/std/testing/types
        :tao3k/kontinuum/std/testing/objects
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/tool-effect-and-causal-handoff
        :tao3k/kontinuum/runtime/emmu-kv/gambit-emmu-slab
        :tao3k/kontinuum/runtime/emmu-kv/short-circuit-mmu
        :tao3k/kontinuum/reasoning/lineage/long-horizon-resumable-coordinator
        :tao3k/kontinuum/reasoning/temporal-causality/think-deduction
        :tao3k/kontinuum/reasoning/temporal-causality/think-stream
        :tao3k/kontinuum/runtime/emmu-kv/features/short-circuit-serving/engine)

(export
  tool-effect-ledger-pbt-test
  causal-handoff-firewall-pbt-test
  std-wave-twelve-tool-handoff-rewind-pbt-test)

;; ============================================================================
;; 1. Hygienic POO PBT + Complexity + Bench: ToolEffectLedgerSpec. (M10 + M18b)
;; ============================================================================

(define-algorithm-spec ToolEffectLedgerSpec. [AlgorithmVerificationSpec.]
  (engine: ToolEffectAndHandoffEngine.)
  (feature: 'tool-effect-and-causal-handoff)
  (zero-ulp?: #t)
  (properties
    (property "arbitrary-stage-commit-retry-rewind-crash-preserves-safety" (_spec)
      (trials: 64) (seed: 12101)
      ((steps (gen-fixnum-range 8 48)))
      (let ((ledger (tool-effect-ledger-create)))
        (let lp ((i 0))
          (if (fx>= i steps)
            (and (tool-effect-ledger-safe? ledger)
                 (fx= (tool-effect-ledger-double-executions ledger) 0)
                 (fx= (tool-effect-ledger-orphaned-effects ledger) 0)
                 (fx= (tool-effect-ledger-uncompensated-breaches ledger) 0)
                 (fx= (fxand (tool-effect-ledger-committed-mask ledger)
                             (tool-effect-ledger-compensated-mask ledger))
                      0))
            (let* ((bit   (arithmetic-shift 1 (fxremainder i 16)))
                   (irrev (fx= (fxremainder i 5) 0))
                   (ep    (tool-effect-ledger-epoch ledger))
                   (mode  (fxremainder i 6)))
              (cond
                ((fx= mode 0)
                 (tool-effect-ledger-stage! ledger bit irrev)
                 (tool-effect-ledger-commit-winner! ledger ep #t (fx* (fx+ i 1) 4)))
                ((fx= mode 1)
                 (tool-effect-ledger-stage! ledger bit irrev)
                 (tool-effect-ledger-commit-winner! ledger (fx- ep 1) #t (fx* i 4)))
                ((fx= mode 2)
                 (tool-effect-ledger-stage! ledger bit #f)
                 (tool-effect-ledger-crash-resume! ledger)
                 (tool-effect-ledger-retry-idempotent! ledger bit #f (fx* i 4)))
                ((fx= mode 3)
                 (let ((fl (tool-effect-ledger-irreversible-floor ledger)))
                   (tool-effect-ledger-guarded-rewind-compensate! ledger (fx+ fl 8) fl bit)))
                ((fx= mode 4)
                 (tool-effect-ledger-guarded-rewind-compensate! ledger 0 32 bit))
                (else
                 (tool-effect-ledger-stage! ledger bit #f)
                 (tool-effect-ledger-abort-staging! ledger)))
              (lp (fx+ i 1))))))))
  (complexity
    (complexity-law "ledger-retry-const-time-across-epoch-history" (_spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((ledger (tool-effect-ledger-create)))
          (let lp ((k 0))
            (when (fx< k (fxmin n 32))
              (tool-effect-ledger-stage! ledger (arithmetic-shift 1 (fxremainder k 20)) #f)
              (tool-effect-ledger-commit-winner! ledger (tool-effect-ledger-epoch ledger) #t k)
              (lp (fx+ k 1))))
          ledger))
      (op: (ledger _n)
        (tool-effect-ledger-retry-idempotent! ledger 1 #f 10))))
  (benchmarks
    (benchmark "tool-effect-ledger-idempotent-probe-hot" (_spec)
      (iters: 8000) (samples: 5) (max-us-per-op: 50.0)
      (setup: ()
        (let ((ledger (tool-effect-ledger-create)))
          (tool-effect-ledger-stage! ledger #b101 #f)
          (tool-effect-ledger-commit-winner! ledger 1 #t 12)
          ledger))
      (op: (ledger)
        (tool-effect-ledger-retry-idempotent! ledger #b1 #f 12)))))

;; ============================================================================
;; 2. Hygienic POO PBT + Complexity + Bench: CausalHandoffFirewallSpec. (M11+M18a)
;; ============================================================================

(define-algorithm-spec CausalHandoffFirewallSpec. [AlgorithmVerificationSpec.]
  (engine: ToolEffectAndHandoffEngine.)
  (feature: 'tool-effect-and-causal-handoff)
  (zero-ulp?: #t)
  (properties
    (property "arbitrary-handoff-drift-reverify-and-ghost-probes-preserve-safety" (_spec)
      (trials: 64) (seed: 12102)
      ((steps (gen-fixnum-range 8 48)))
      (let ((fw     (causal-handoff-create 4 #b0011))
            (ledger (tool-effect-ledger-create)))
        (tool-effect-ledger-stage! ledger #b0001 #f)
        (tool-effect-ledger-commit-winner! ledger 1 #t 10)
        (tool-effect-ledger-stage! ledger #b0010 #f)
        (let lp ((i 0))
          (if (fx>= i steps)
            (and (causal-handoff-safe? fw)
                 (fx= (causal-handoff-stale-handoffs fw) 0)
                 (fx= (causal-handoff-cross-agent-phantoms fw) 0)
                 (fx<= (causal-handoff-peak-payload-slots fw) 4)
                 (fx= (fxand (causal-handoff-sealed-mask fw)
                             (causal-handoff-dirty-mask fw))
                      0))
            (let* ((wep  (causal-handoff-world-epoch fw))
                   (mode (fxremainder i 6)))
              (cond
                ((fx= mode 0)
                 (causal-handoff-admit-fields! fw wep #b0100 #b0001 2 #t #t ledger))
                ((fx= mode 1)
                 (causal-handoff-admit-fields! fw (fx- wep 1) #b1000 #b0001 2 #t #t ledger))
                ((fx= mode 2)
                 (causal-handoff-admit-fields! fw wep #b1000 #b0010 2 #t #t ledger))
                ((fx= mode 3)
                 (causal-handoff-admit-fields! fw wep #b1000 #b0001 2 #t #f ledger))
                ((fx= mode 4)
                 (causal-handoff-admit-fields! fw wep #b1000 #b0001 16 #t #t ledger))
                (else
                 (causal-handoff-world-shift! fw #b0001)
                 (causal-handoff-surgical-reverify! fw #b0001)))
              (lp (fx+ i 1))))))))
  (complexity
    (complexity-law "handoff-admit-const-time-independent-of-horizon" (_spec)
      (class: 'O-const)
      (sizes: (64 256 1024 4096))
      (setup: (n)
        (let ((fw     (causal-handoff-create 4 #b1111))
              (ledger (tool-effect-ledger-create)))
          (tool-effect-ledger-stage! ledger #b1 #f)
          (tool-effect-ledger-commit-winner! ledger 1 #t 10)
          (let lp ((k 0))
            (when (fx< k (fxmin n 64))
              (causal-handoff-world-shift! fw #b1)
              (causal-handoff-surgical-reverify! fw #b1)
              (lp (fx+ k 1))))
          (cons fw ledger)))
      (op: (pair _n)
        (let ((fw (car pair)) (ledger (cdr pair)))
          (causal-handoff-admit-fields!
            fw (causal-handoff-world-epoch fw) #b10000 #b1 2 #t #t ledger)))))
  (benchmarks
    (benchmark "causal-handoff-admit-fields-hot" (_spec)
      (iters: 8000) (samples: 5) (max-us-per-op: 50.0)
      (setup: ()
        (let ((fw     (causal-handoff-create 4 #b1111))
              (ledger (tool-effect-ledger-create)))
          (tool-effect-ledger-stage! ledger #b1 #f)
          (tool-effect-ledger-commit-winner! ledger 1 #t 10)
          (cons fw ledger)))
      (op: (pair)
        (let ((fw (car pair)) (ledger (cdr pair)))
          (causal-handoff-admit-fields!
            fw (causal-handoff-world-epoch fw) #b10000 #b1 2 #t #t ledger))))))

(define-algorithm-test-suite tool-effect-ledger-pbt-test
  "Wave-12 ToolEffectLedger POO PBT, Complexity & Benchmark Suite"
  ToolEffectLedgerSpec.)
(define-algorithm-test-suite causal-handoff-firewall-pbt-test
  "Wave-12 CausalHandoffFirewall POO PBT, Complexity & Benchmark Suite"
  CausalHandoffFirewallSpec.)

;; ============================================================================
;; 3. Full 8-Plane E2E Closed-Loop Tests (Runtime + Reasoning + Server)
;; ============================================================================

(def (make-tmp-wave-twelve-dir tag)
  (let ((dir (string-append "/tmp/kontinuum-w12-" tag "-" (number->string (random-integer 1000000)))))
    (create-directory* dir)
    dir))

(def std-wave-twelve-tool-handoff-rewind-pbt-test
  (test-suite "Wave-12 Formal-Verification-Driven Closure (Ceilings XXV-XXVI + M18 + Zero-Alloc Serving)"
    (test-case "8-Plane LongHorizonResumableCoordinator closes M6-M11 + M16 + M18 end-to-end"
      (let* ((rt      (make-lh-resumable-runtime))
             (ledger  (lh-rt-effect-ledger rt))
             (handoff (lh-rt-handoff-firewall rt)))
        ;; Stage speculative compensable tool #b0001 and abort -> 0 orphaned mutations
        (check (lh-rt-stage-tool-effect! rt #b0001 #f) => #t)
        (check (lh-rt-abort-tool-staging! rt) => #t)
        (check (tool-effect-ledger-committed-mask ledger) => 0)
        (check (tool-effect-ledger-orphaned-effects ledger) => 0)

        ;; Fork speculative branches, stage compensable #b0001 + irreversible #b0010, commit winner
        (check (lh-rt-fork-speculative-branches! rt 3) => 3)
        (check (lh-rt-stage-tool-effect! rt #b0001 #f) => #t)
        (check (lh-rt-stage-tool-effect! rt #b0010 #t) => #t)
        (check (lh-rt-commit-branch-winner! rt 1 #b0001 #t 24) => #t)
        (check (tool-effect-ledger-committed-mask ledger) => #b0011)
        (check (tool-effect-ledger-irreversible-mask ledger) => #b0010)
        (check (tool-effect-ledger-irreversible-floor ledger) => 24)

        ;; Stage volatile #b0100 then crash & resume -> volatile dropped, committed deduplicated
        (check (lh-rt-stage-tool-effect! rt #b0100 #f) => #t)
        (check (lh-rt-simulate-crash-and-resume! rt) => #t)
        (check (tool-effect-ledger-staged-mask ledger) => 0)
        (check (lh-rt-retry-idempotent-tool! rt #b0001 #f 24) => #f) ;; M10 blocked replay!
        (check (tool-effect-ledger-double-executions ledger) => 0)

        ;; M18b: Rewind below irreversible floor (24) or targeting irreversible #b0010 fails closed
        (check (lh-rt-guarded-rewind-compensate-tools! rt 12 0 #b0001) => #f)
        (check (lh-rt-guarded-rewind-compensate-tools! rt 32 0 #b0010) => #f)
        ;; Valid rewind at pos=32 targeting compensable #b0001 compensates once & moves to compensatedMask
        (check (lh-rt-guarded-rewind-compensate-tools! rt 32 0 #b0001) => #t)
        (check (tool-effect-ledger-committed-mask ledger) => #b0010)
        (check (tool-effect-ledger-compensated-mask ledger) => #b0001)
        ;; Zombie replay of compensated #b0001 is permanently blocked
        (check (lh-rt-retry-idempotent-tool! rt #b0001 #f 40) => #f)

        ;; M18a: Handoff carrying compensated tool #b0001 OR unclosed think OR oversized slots rejected
        (let ((wep (causal-handoff-world-epoch handoff)))
          (check (lh-rt-admit-handoff-envelope!
                   rt (causal-handoff-make-envelope wep #b10000 #b0001 2 #t #t))
                 => #f)
          (check (lh-rt-admit-handoff-envelope!
                   rt (causal-handoff-make-envelope wep #b10000 #b0010 2 #t #f))
                 => #f)
          (check (lh-rt-admit-handoff-envelope!
                   rt (causal-handoff-make-envelope wep #b10000 #b0010 32 #t #t))
                 => #f)
          ;; Valid emitted handoff carries only live committed tool #b0010 -> accepted!
          (let ((good-env (lh-rt-emit-handoff-envelope rt #b0001 2 #t #t)))
            (check (causal-handoff-envelope-tool-mask good-env) => #b0010)
            (check (lh-rt-admit-handoff-envelope! rt good-env) => #t))
          ;; Lock-step M9 + M11 external world shift invalidates #b0001, rejects stale epoch & dirty bit
          (lh-rt-apply-world-drift! rt #b0001)
          (check (lh-rt-admit-handoff-envelope!
                   rt (causal-handoff-make-envelope wep #b10000 #b0010 2 #t #t))
                 => #f)
          (check (lh-rt-admit-handoff-envelope!
                   rt (causal-handoff-make-envelope (causal-handoff-world-epoch handoff) #b0001 #b0010 2 #t #t))
                 => #f)
          ;; Surgical re-verify restores acceptance
          (lh-rt-surgical-reverify! rt #b0001)
          (check (lh-rt-admit-handoff-envelope!
                   rt (causal-handoff-make-envelope (causal-handoff-world-epoch handoff) #b0001 #b0010 2 #t #t))
                 => #t))

        ;; Verify summary invariants
        (let ((s (lh-rt-summary rt)))
          (check (cdr (assq 'effect-ledger-safe? s)) => #t)
          (check (cdr (assq 'handoff-firewall-safe? s)) => #t)
          (check (fx>= (cdr (assq 'tool-blocked-replays s)) 2) => #t)
          (check (cdr (assq 'tool-compensations s)) => 1)
          (check (fx>= (cdr (assq 'tool-floor-breaches-blocked s)) 2) => #t)
          (check (fx>= (cdr (assq 'handoff-ghost-tool-blocked s)) 1) => #t)
          (check (fx>= (cdr (assq 'handoff-unclosed-think-blocked s)) 1) => #t))))

    (test-case "Reasoning.temporal-causality think-stream x ToolEffectLedger (M10 x M15 x M16 x M18)"
      (let* ((req-id "w12-think-req")
             (spec   (make-ascent-think-spec '() '() '() '()))
             (ledger (tool-effect-ledger-create))
             (fw     (causal-handoff-create 4 #b1111)))
        (attach-req-ascent-think-stream! req-id spec #t)
        ;; Commit irreversible tool #b01 at pos=16 and compensable tool #b10 at pos=28
        (tool-effect-ledger-stage! ledger #b01 #t)
        (tool-effect-ledger-commit-winner! ledger 1 #t 16)
        (tool-effect-ledger-stage! ledger #b10 #f)
        (tool-effect-ledger-commit-winner! ledger 2 #t 28)

        ;; Sync floor into think-stream -> unified floor == 16
        (check (ascent-think-sync-effect-ledger! req-id ledger) => 16)
        ;; Rewind to pos=10 (< floor 16) fails closed
        (check (ascent-think-guarded-rewind-with-ledger! req-id ledger 10 #b10) => 'unresolved)
        ;; Rewind targeting irreversible bit #b01 at pos=20 fails closed
        (check (ascent-think-guarded-rewind-with-ledger! req-id ledger 20 #b01) => 'unresolved)
        ;; Rewind targeting compensable bit #b10 at pos=20 atomically compensates & admits rewind!
        (check (ascent-think-guarded-rewind-with-ledger! req-id ledger 20 #b10) => 'rewind-admitted)
        (check (tool-effect-ledger-compensated-mask ledger) => #b10)
        (check (ascent-think-consume-pending-rewind! req-id) => #t)

        ;; M16 x M18a: Emitting handoff while `s.closed? == #f` produces think-closed=#f -> rejected!
        (let ((open-env (ascent-think-emit-certified-handoff req-id fw ledger #b0011 2)))
          (check (causal-handoff-envelope-think-closed? open-env) => #f)
          (check (causal-handoff-admit-envelope! fw open-env ledger) => #f))
        ;; Close `<think>` -> handoff admitted!
        (let ((st (lookup-req-ascent-think-stream req-id)))
          (ascent-think-stream-closed?-set! st #t))
        (let ((closed-env (ascent-think-emit-certified-handoff req-id fw ledger #b0011 2)))
          (check (causal-handoff-envelope-think-closed? closed-env) => #t)
          (check (causal-handoff-admit-envelope! fw closed-env ledger) => #t))
        (detach-req-ascent-think-stream! req-id)))

    (test-case "Server.epistemic-plane zero-alloc handle-fast! + M10/M11/M18 live serving integration"
      (let* ((dir  (make-tmp-wave-twelve-dir "srv"))
             (sp   (epistemic-serving-plane-create "w12-mod" dir "m" "g" "a" 64))
             (fwht (u64vector #x101 #x202 #x303 #x404 #x505))
             (eva  (make-eva #x12345 #x77 #x11 #x2222 fwht 1 #f)))
        ;; Before boot barrier opens, handle-fast! fails closed
        (let-values (((st sl val)
                      (epistemic-serving-plane-handle-fast!
                        sp #x12345 #x77 #x11 #x2222 fwht #f 41)))
          (check st => 'boot-barrier-not-ready)
          (check sl => -1)
          (check val => #f))

        ;; Open boot barrier and install L0 morphism in slot 0
        (epistemic-serving-plane-boot! sp 1 #f)
        (.call (epistemic-serving-plane-emmu sp) install-l0!
               0 eva (lambda (x) (fx+ x 1)) #f +emmu-default-trust-radius+ 101 202)

        ;; Fast-path L0 hit with zero POO `.o` return allocation
        (let-values (((st sl val)
                      (epistemic-serving-plane-handle-fast!
                        sp #x12345 #x77 #x11 #x2222 fwht #f 41 #f (u8vector 1 2 3 4) 150)))
          (check st => 'l0-short-circuit)
          (check sl => 0)
          (check val => 42))

        ;; IntentOpen still fails closed to l2-fault on fast path (R2 firewall preserved!)
        (let-values (((st sl val)
                      (epistemic-serving-plane-handle-fast!
                        sp #x12345 #x77 #x11 #x2222 fwht #t 41)))
          (check st => 'l2-fault))

        ;; Live M10 tool commit + M18b guarded rewind + M11/M18a handoff firewall on serving plane
        (check (epistemic-serving-plane-stage-tool! sp #b101 #f) => #t)
        (check (epistemic-serving-plane-commit-tools! sp 1 #t 20) => #t)
        (check (epistemic-serving-plane-guarded-rewind! sp 20 0 #b001) => #t)
        ;; Ghost/compensated bit #b001 rejected, live bit #b100 admitted
        (check (epistemic-serving-plane-admit-handoff!
                 sp (causal-handoff-make-envelope 1 #b1000 #b001 2 #t #t))
               => #f)
        (check (epistemic-serving-plane-admit-handoff!
                 sp (causal-handoff-make-envelope 1 #b1000 #b100 2 #t #t))
               => #t)
        (let ((m (epistemic-serving-plane-metrics sp 1.0)))
          (check (.@ m effect-ledger-safe?) => #t)
          (check (.@ m handoff-safe?) => #t))))))
