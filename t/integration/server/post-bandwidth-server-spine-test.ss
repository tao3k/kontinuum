;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Wave-10C (ADR-0192) Integration, Property-Based, Complexity & Concurrency
;;; Test Suite (`t/integration/server/post-bandwidth-server-spine-test.ss`):
;;;   1. Live `Server.scheduler-plane` `epistemic-frame-scheduler.ss`:
;;;      Symbolic-First P-core closure, L0 TLB short-circuit + IntentOpen firewall,
;;;      Red-Blue R1 cold-novelty fast-bypass, 120Hz FrameQuantumBank UI headroom
;;;      (`>= 4333 us`), fg/pressure bg isolation, 3-Trigger Fault Elevator,
;;;      and live VCV / NSR telemetry.
;;;   2. Live `Server.epistemic-plane` `frontier-governance.ss`:
;;;      Confluent Graph-Diff wave commit + Ceiling XIV reversible cone rewind,
;;;      Ceiling X (Defect M1) Unsat-Core -> `LineagePoolDrafter.` auto-quarantine,
;;;      Ceiling VIII/XI/XII portable cartridge + Super-Byzantine CRDT anti-DoS +
;;;      inductively sound verifier refinement + Sovereign Godelian epoch gate,
;;;      and Ceiling IX margin-certified depth-adaptive early-exit.
;;;   3. Lock-Sharded Actor-Fanout `LineagePoolDrafter.` (`w=8` parallel contention)
;;;      + Post-Bandwidth `lineage-pool-propose-vsync!` & `draft-provider-vsync-width-cap`.

(import :std/test
        :tao3k/kontinuum/std/testing/macros
        :tao3k/kontinuum/std/algorithms/lineage-pool
        :tao3k/kontinuum/std/algorithms/epistemic-governor
        :tao3k/kontinuum/runtime/epistemic-collapse/features/epistemic-frame-scheduler/scheduler
        :tao3k/kontinuum/runtime/residency/features/frontier-governance/coordinator
        :tao3k/kontinuum/server/scheduler-plane/features/speculative-cascade/draft-provider)

(export post-bandwidth-server-spine-test)

(def (%make-req bisim inv dom fa fb fc fd fe unres choices fp-known? gram? gpu-us wbytes ebits)
  (make-epistemic-request-desc bisim inv dom fa fb fc fd fe unres choices fp-known? gram? gpu-us wbytes ebits))

(def post-bandwidth-server-spine-test
  (test-suite "Wave-10C Post-Bandwidth Server Spine, Frontier Governance & Sharded Lineage"

    (test-case "1. EpistemicFrameScheduler Symbolic-First, L0 TLB, IntentOpen & 120Hz FrameQuantumBank"
      (let ((sched (epistemic-frame-scheduler-create 256)))
        (check (epistemic-scheduler-begin-vsync-frame! sched 0 0) => 1)
        ;; One-shot (`seen=1`) compile rejected (Red-Blue R4 zero compile waste)
        (check (epistemic-scheduler-install-morphism!
                sched 1001 7 1 11 22 33 44 55 901 777 #b0011 #t (lambda (x) x) 1 #t)
               => -1)
        ;; Two-hit (`seen=2`) SpecComplete install admitted
        (let ((slot-ok (epistemic-scheduler-install-morphism!
                        sched 1001 7 1 11 22 33 44 55 901 777 #b0011 #t (lambda (x) x) 2 #t))
              (slot-io (epistemic-scheduler-install-morphism!
                        sched 2002 7 1 11 22 33 44 55 902 778 #b0100 #f (lambda (x) x) 2 #t)))
          (check (>= slot-ok 0) => #t)
          (check (>= slot-io 0) => #t)

          ;; Stage 0: Symbolic-First P-core (`unresolved == 0`, 0 GPU, 0 B DRAM)
          (let ((v0 (epistemic-scheduler-admit-request!
                     sched (%make-req 9999 0 1 0 0 0 0 0 0 1 #t #t 1400 2000000 12.0))))
            (check (epistemic-dispatch-verdict-route v0) => 'pcore-zero-dram)
            (check (epistemic-dispatch-verdict-granted-us v0) => 0)
            (check (epistemic-dispatch-verdict-silent-dram? v0) => #t))

          ;; Stage 1: L0 Pure-Gambit TLB hit (`~250 ns`, 0 B DRAM)
          (let ((v1 (epistemic-scheduler-admit-request!
                     sched (%make-req 1001 7 1 11 22 33 44 55 2 8 #t #t 1400 4000000 16.0))))
            (check (epistemic-dispatch-verdict-route v1) => 'l0-tlb-short-circuit)
            (check (epistemic-dispatch-verdict-granted-us v1) => 0)
            (check (epistemic-dispatch-verdict-silent-dram? v1) => #t)
            (check (epistemic-dispatch-verdict-tlb-slot v1) => slot-ok))

          ;; Red-Blue R2: IntentOpen autonomy firewall never silently commits
          (let ((v-io (epistemic-scheduler-admit-request!
                       sched (%make-req 2002 7 1 11 22 33 44 55 2 8 #t #t 1400 4000000 8.0))))
            (check (epistemic-dispatch-verdict-route v-io) => 'intent-open-panel)
            (check (epistemic-dispatch-verdict-granted-us v-io) => 0))

          ;; Surgical causal-cone invalidation: dirty bit #b0100 evicts slot-io, keeps slot-ok!
          (check (epistemic-scheduler-invalidate-cone! sched #b0100) => 1)
          (let ((v1-still (epistemic-scheduler-admit-request!
                           sched (%make-req 1001 7 1 11 22 33 44 55 2 8 #t #t 1400 4000000 16.0))))
            (check (epistemic-dispatch-verdict-route v1-still) => 'l0-tlb-short-circuit))

          ;; Stage 3: Genuine L3 misses obey 120Hz FrameQuantumBank (`fg + bg <= 4000`, headroom `>= 4333`)
          (let* ((l3-req (%make-req 5555 1 1 1 2 3 4 5 4 64 #t #f 2200 10000000 20.0))
                 (va (epistemic-scheduler-admit-request! sched l3-req))
                 (vb (epistemic-scheduler-admit-request! sched l3-req))
                 (vc (epistemic-scheduler-admit-request! sched l3-req)))
            ;; Clamped to 1500 us each: 1500 + 1500 = 3000 <= 4000, 3rd (1500) deferred cleanly!
            (check (epistemic-dispatch-verdict-route va) => 'l3-decision-panel)
            (check (epistemic-dispatch-verdict-granted-us va) => 1500)
            (check (epistemic-dispatch-verdict-no-allocate-slc? va) => #t)
            (check (epistemic-dispatch-verdict-route vb) => 'l3-decision-panel)
            (check (epistemic-dispatch-verdict-granted-us vb) => 1500)
            (check (epistemic-dispatch-verdict-route vc) => 'l3-deferred-vsync)
            (check (epistemic-dispatch-verdict-granted-us vc) => 0)
            (check (>= (epistemic-dispatch-verdict-ui-headroom-us vc) 4333) => #t))

          ;; Foreground waiting strictly blocks background work (`0 us`)
          (epistemic-scheduler-begin-vsync-frame! sched 1 0)
          (check (epistemic-scheduler-admit-bg-work! sched 500) => 0)
          ;; Calm frame admits bounded background work (`<= 1500 us`)
          (epistemic-scheduler-begin-vsync-frame! sched 0 0)
          (check (epistemic-scheduler-admit-bg-work! sched 2500) => 1500)

          ;; 3-Trigger Fault Elevator & SLC 3-partition quota
          (check (epistemic-scheduler-elevator-tick! sched 0 1 10) => #t)
          (check (epistemic-scheduler-elevator-tick! sched 5 4 10) => #t)
          (check (epistemic-scheduler-elevator-tick! sched 5 1 2000) => #t)
          (check (epistemic-scheduler-elevator-tick! sched 5 1 100) => #f)
          (check (epistemic-scheduler-slc-admitted? 8 6 10 32) => #t)
          (check (epistemic-scheduler-slc-admitted? 10 8 12 32) => #f)

          ;; Telemetry check: NSR > 0.0, VCV > 0.0, UI headroom >= 4333
          (let ((tel (epistemic-scheduler-telemetry sched 0.5)))
            (check (> (cdr (assq 'nsr tel)) 0.0) => #t)
            (check (> (cdr (assq 'vcv-bits-per-sec tel)) 0.0) => #t)
            (check (>= (cdr (assq 'ui-headroom-us tel)) 4333) => #t)
            (check (cdr (assq 'tlb-within-quota? tel)) => #t)))))

    (test-case "2. FrontierGovernance Ceilings VII-XIV & Unsat-Core -> LineagePool Quarantine Bridge"
      (let* ((lp (lineage-pool-create 16 256))
             (coord (frontier-governance-create 32 256 #b0111 #b1111 lp))
             (toks (s32vector 10 20 30 40 50 60 70 80))
             (hist (s32vector 10 20 30))
             (out  (make-s32vector 16 0)))
        ;; Link child lineage 202 -> parent lineage 101 in LineagePoolDrafter
        (lineage-pool-append! lp 101 toks 8 1)
        (check (lineage-pool-link-parent! lp 202 101) => #t)
        ;; Before refutation, child 202 inherits parent 101 drafts via VSync gate
        (let-values (((tier n) (lineage-pool-propose-vsync! lp 202 hist 3 8 2 90 #f out)))
          (check tier => 'tier1-lineage-draft)
          (check (> n 0) => #t))
        ;; Tier-0 forced singleton bypasses drafting (`0` draft overhead)
        (let-values (((tier n) (lineage-pool-propose-vsync! lp 202 hist 3 8 2 90 #t out)))
          (check tier => 'tier0-forced-zero-dram)
          (check n => 0))

        ;; Defect M1: Unverified peer censorship clause MUST NOT quarantine lineage 101!
        (check (frontier-refute-and-quarantine! coord 101 #t #t #f #t)
               => 'reject-unverified-censorship)
        (check (lineage-pool-quarantined? lp 101) => #f)
        (check (lineage-pool-quarantined? lp 202) => #f)

        ;; Witness-verified counterfactual refutation learns Unsat-Core AND quarantines 101 -> 202!
        (check (frontier-refute-and-quarantine! coord 101 #t #t #t #t)
               => 'refute-pre-execution)
        (check (frontier-motif-refuted? coord 101) => #t)
        (check (lineage-pool-quarantined? lp 101) => #t)
        (check (lineage-pool-quarantined? lp 202) => #t)
        ;; Repeat proposal blocked in O(1) by Unsat-Core cache (0 retry amnesia)
        (check (frontier-refute-and-quarantine! coord 101 #t #t #t #t)
               => 'refute-cached-unsat-core)
        ;; Quarantined child lineage 202 now emits 0 dead drafts!
        (let-values (((tier n) (lineage-pool-propose-vsync! lp 202 hist 3 8 2 90 #f out)))
          (check tier => 'quarantined-dead-cone)
          (check n => 0))

        ;; Ceiling VII + XIV: Disjoint Graph-Diff wave commits atomically; overlap rejected; rewind lossless
        (let-values (((v-ov ep-ov)
                      (frontier-commit-graph-diff-wave! coord '((1 . 11) (1 . 22)) 0 1 #t)))
          (check v-ov => 'reject-overlapping-cone)
          (check ep-ov => 1))
        (let-values (((v-ok ep-ok)
                      (frontier-commit-graph-diff-wave! coord '((1 . 42) (2 . 99)) 0 1 #t)))
          (check v-ok => 'commit-atomic-wave)
          (check ep-ok => 2)
          (check (frontier-cone-value coord 1) => 42)
          (check (frontier-cone-value coord 2) => 99))
        ;; Stale epoch replay rejected
        (let-values (((v-st ep-st)
                      (frontier-commit-graph-diff-wave! coord '((3 . 7)) 0 1 #t)))
          (check v-st => 'reject-stale-epoch)
          (check ep-st => 2))
        ;; Rewind cone 1 only -> cone 1 returns to 0, cone 2 untouched (99)!
        (check (frontier-rewind-causal-cone! coord 1) => 1)
        (check (frontier-cone-value coord 1) => 0)
        (check (frontier-cone-value coord 2) => 99)

        ;; Ceiling VIII: Portable cartridge cap confinement, probation, and O(1) foreign revocation
        (check (frontier-admit-portable-cartridge! coord #t #t #t #t #b1001 1 1 5)
               => 'reject-capability-escalation)
        (check (frontier-admit-portable-cartridge! coord #t #t #t #t #b0011 1 1 0)
               => 'admit-imported-probation)
        (check (frontier-admit-portable-cartridge! coord #t #t #t #t #b0011 1 1 1)
               => 'admit-l0-active)
        (check (frontier-revoke-foreign-namespace! coord) => 2)
        ;; Old foreign cartridge (rev=1 < 2) revoked; native (ns=0) unaffected!
        (check (frontier-admit-portable-cartridge! coord #t #t #t #t #b0011 1 1 5)
               => 'reject-revoked-namespace)
        (check (frontier-admit-portable-cartridge! coord #t #t #t #t #b0011 0 1 5)
               => 'admit-l0-active)

        ;; Ceiling XI: Super-Byzantine CRDT merge & <= 500 us anti-DoS cap
        (let-values (((v-dos m0) (frontier-ingest-byzantine-pcm! coord #b0100 #t #b0011 2 999)))
          (check v-dos => 'drop-antidos-budget)
          (check m0 => 0))
        (let-values (((v-byz m1) (frontier-ingest-byzantine-pcm! coord #b0100 #f #b0011 2 100)))
          (check v-byz => 'reject-byzantine-unproved)
          (check m1 => 0))
        (let-values (((v-ok1 m2) (frontier-ingest-byzantine-pcm! coord #b0010 #t #b0011 2 120)))
          (check v-ok1 => 'merge-crdt-verified)
          (check m2 => #b0010))
        (let-values (((v-ok2 m3) (frontier-ingest-byzantine-pcm! coord #b0100 #t #b0011 2 120)))
          (check v-ok2 => 'merge-crdt-verified)
          (check m3 => #b0110))

        ;; Ceiling XII: Sound verifier refinement blocks reward hack; Sovereign Godelian epoch
        (let-values (((ok-hack f0) (frontier-evolve-verifier-tactic! coord #b10000 #t)))
          (check ok-hack => #f)
          (check f0 => #b0001))
        (let-values (((ok-snd f1) (frontier-evolve-verifier-tactic! coord #b0110 #t)))
          (check ok-snd => #t)
          (check f1 => #b0111))
        (check (frontier-advance-godelian-epoch! coord #f) => 1)
        (check (frontier-advance-godelian-epoch! coord #t) => 2)

        ;; Ceiling IX: Margin-certified depth-adaptive early-exit
        (check (frontier-certify-depth-exit coord 2000 200 800 #t 745) => 'exit-early-certified)
        (check (frontier-certify-depth-exit coord 1800 200 800 #t 745) => 'continue-full-depth)
        (check (frontier-certify-depth-exit coord 2000 200 800 #f 745) => 'continue-full-depth)))

    (test-case "3. Sharded Actor-Fanout 8-Thread Parallel LineagePool & VSync Width Cap Properties"
      (let* ((lp (lineage-pool-create 32 512))
             (n-workers 8)
             (iters 500)
             (ok-vec (make-vector n-workers #f)))
        ;; Populate 8 distinct lineage slots
        (let lp-init ((w 0))
          (when (fx< w n-workers)
            (let ((base (fx* (fx+ w 1) 1000))
                  (toks (make-s32vector 64 0)))
              (let lp-t ((i 0))
                (when (fx< i 64)
                  (s32vector-set! toks i (fx+ base i))
                  (lp-t (fx+ i 1))))
              (lineage-pool-append! lp (fx+ w 101) toks 64 1))
            (lp-init (fx+ w 1))))
        ;; Run 8 Actor-Fanout Gerbil threads concurrently probing distinct slots (zero pool-lock serialization)
        (let ((threads
                (let lp-sp ((w 0) (acc '()))
                  (if (fx>= w n-workers)
                    (reverse acc)
                    (let ((wid w))
                      (lp-sp (fx+ w 1)
                             (cons
                               (spawn
                                 (lambda ()
                                   (let* ((base (fx* (fx+ wid 1) 1000))
                                          (key  (fx+ wid 101))
                                          (hist (s32vector (fx+ base 10) (fx+ base 11) (fx+ base 12)))
                                          (out  (make-s32vector 16 0))
                                          (all-ok #t))
                                     (let lp-i ((k 0))
                                       (when (fx< k iters)
                                         (let ((n (lineage-pool-propose-ngram! lp key hist 3 6 2 out #f)))
                                           (unless (and (fx= n 6)
                                                        (fx= (s32vector-ref out 0) (fx+ base 13)))
                                             (set! all-ok #f)))
                                         (lp-i (fx+ k 1))))
                                     (vector-set! ok-vec wid all-ok))))
                               acc)))))))
          (for-each thread-join! threads))
        (let lp-chk ((w 0))
          (when (fx< w n-workers)
            (check (vector-ref ok-vec w) => #t)
            (lp-chk (fx+ w 1))))
        (check (lineage-pool-hits lp) => (fx* n-workers iters))
        ;; VSync draft-provider tree-width clamp property (`0 <= cap <= 16`)
        (check-property "vsync-draft-width-clamp-bounded"
          (trials: 64) (seed: 3191)
          ((req-w (gen-fixnum-range 0 64))
           (pt-us (gen-fixnum-range 40 300)))
          (let ((c (draft-provider-vsync-width-cap req-w pt-us)))
            (if (fx<= req-w 0)
              (fx= c 0)
              (and (fx>= c 1) (fx<= c 16) (fx<= c req-w)))))))))
