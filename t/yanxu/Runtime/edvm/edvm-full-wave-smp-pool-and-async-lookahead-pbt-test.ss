;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Integration Tests for Reusable Full-Wave Gambit SMP
;;; Worker Pool (Steps Attention/SSM, MoE, Shared-FFN, Epilogue, LM-Head)
;;; and Overlapped Async Cross-Layer Cold-Ring Lookahead Prefetch.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/uma-coexistent-moe-governor
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-full-wave-smp-pool-and-async-lookahead-pbt-test)

(def (%make-test-moe-model hdim moed shd n-layers n-experts topk vsz)
  (let ((m (model-create-gqa-moe n-layers hdim 2 2 1 n-experts topk moed shd vsz 32 42)))
    (model-set-moe-routing-kind! m 1)
    (let ((lvec (model-prop m 'layers)))
      (let llp ((l 0))
        (when (fx< l n-layers)
          (let ((lw (vector-ref lvec l))
                (bv (make-f32vector n-experts 0.0)))
            (f32vector-set! bv 0 0.8)
            (let elp ((e 1))
              (when (fx<= e (fxmin 3 (fx- n-experts 1)))
                (f32vector-set! bv e 1.15)
                (elp (fx+ e 1))))
            (layer-weights-moe-router-bias-set! lw bv))
          (llp (fx+ l 1)))))
    m))

(def (%f32vec-bit-equal? a b)
  (and (f32vector? a) (f32vector? b) (f32-bit-equal? a b)))

(def (%attach-slab-bank! m nl ne hdim moed path exact? wcap demote-to-tier)
  (let* ((eb    (fx* (fx+ (fx* 2 moed hdim) (fx* hdim moed)) 4))
         (q2b   (fx+ (fx* 2 (elastic-slab-q2-bytes (fxquotient (fx* moed hdim) 32)))
                     (elastic-slab-q2-bytes (fxquotient (fx* hdim moed) 32))))
         (eorab (fx+ (fx* 2 (elastic-slab-eora-factor-bytes moed hdim 2))
                     (elastic-slab-eora-factor-bytes hdim moed 2)))
         (bk    (create-intent-moe-bank nl ne base-core-cap: 1 cap-per-layer: ne
                                        expert-bytes: eb q2-bytes: q2b eora-bytes: eorab
                                        exact-lossless?: exact?))
         (st    (create-physical-elastic-moe-store nl ne hdim moed
                                                   eora-rank: 2 power-iters: 2
                                                   ring-cap-bytes: 65536
                                                   backing-path: path
                                                   exact-window-cap: wcap)))
    (let llp ((l 0))
      (when (fx< l nl)
        (let elp ((e 1))
          (when (fx< e ne)
            (set! (intent-moe-slot-tier (intent-moe-slot-ref bk l e)) 'hot-resident)
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (physical-elastic-moe-bind-model-weights!
      st bk (model-prop m 'layers)
      layer-weights-moe-w-gate layer-weights-moe-w-up layer-weights-moe-w-down)
    (when demote-to-tier
      (let llp ((l 0))
        (when (fx< l nl)
          (let elp ((e 1))
            (when (fx< e ne)
              (let ((sl (intent-moe-slot-ref bk l e)))
                (set! (intent-moe-slot-tier sl) demote-to-tier)
                (physical-elastic-moe-transition-slot! st l e 'hot-resident demote-to-tier))
              (elp (fx+ e 1))))
          (llp (fx+ l 1)))))
    (values bk st)))

(def (%run-batched-waves m bk B n-waves workers)
  (let* ((mseq  (model-prop m 'max-seq-len 32))
         (nl    (model-n-layers m))
         (arena (emmu-arena-create (fx* B 8) (model-kv-block-bytes m)))
         (bc    (batch-ctx-create m B mseq))
         (seqs  (make-vector B #f))
         (toks  '())
         (lvecs '()))
    (batch-set-smp-workers! bc workers)
    (let slp ((b 0))
      (when (fx< b B)
        (let ((sq (emmu-seq-create arena 4)))
          (when bk
            (let ((mf (create-edvm-seq-manifold mseq nl)))
              (edvm-manifold-set-moe-residency-bank! mf bk)
              (attach-edvm-manifold! sq mf)))
          (vector-set! seqs b sq))
        (slp (fx+ b 1))))
    (let wlp ((w 0))
      (when (fx< w n-waves)
        (batch-reset! bc)
        (let blp ((b 0))
          (when (fx< b B)
            (batch-push-unmasked! bc (vector-ref seqs b) w (fxmodulo (+ (* w 11) (* b 7) 1) (model-vocab-size m)))
            (blp (fx+ b 1))))
        (batch-exec! m bc 1)
        (let blp ((b 0))
          (when (fx< b B)
            (set! toks  (cons (batch-result-token bc b) toks))
            (set! lvecs (cons (f32vector-copy (vector-ref (batch-context-logits-rows bc) b)) lvecs))
            (blp (fx+ b 1))))
        (wlp (fx+ w 1))))
    (let ((spawns     (batch-smp-pool-spawn-count bc))
          (dispatches (batch-smp-pool-dispatch-count bc))
          (pwaves     (batch-smp-parallel-waves bc)))
      (batch-ctx-destroy! bc)
      (emmu-arena-destroy! arena)
      (values (reverse toks) (reverse lvecs) spawns dispatches pwaves))))

(def edvm-full-wave-smp-pool-and-async-lookahead-pbt-test
  (test-suite "Runtime.Edvm Full-Wave Reusable SMP Pool and Overlapped Async Cold-Ring Lookahead"

    (test-case "reusable SMP pool spawns once, runs Steps 3a/3b/3c/4 in parallel, and preserves 0-ULP parity (Dense + Shared FFN + Elastic Q2+EoRA)"
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 3) (ne 8) (hdim 64) (moed 64) (shd 32) (vsz 64) (B 6) (nw 3)
                 (m  (%make-test-moe-model hdim moed shd nl ne 2 vsz)))
            ;; 1. Dense all-hot with Shared FFN: workers=1 vs workers=4
            (let-values (((t1 l1 sp1 dp1 pw1) (%run-batched-waves m #f B nw 1))
                         ((t4 l4 sp4 dp4 pw4) (%run-batched-waves m #f B nw 4)))
              (check (equal? t1 t4) => #t)
              (check (andmap %f32vec-bit-equal? l1 l4) => #t)
              (check sp1 => 0)
              (check dp1 => 0)
              ;; Strictly 3 helpers spawned ONCE across all 3 waves * 3 layers!
              (check sp4 => 3)
              ;; Every wave runs: 3 layers * (3a + 3b-routed + 3b-shared + 3c) + 4 = 13 dispatches * 3 = 39!
              (check (fx>= dp4 (* nw (+ (* nl 4) 1))) => #t)
              (check pw4 => (* nw nl)))
            ;; 2. Elastic Q2+EoRA (13.6% RAM): workers=1 vs workers=4
            (let-values (((bk1 st1) (%attach-slab-bank! m nl ne hdim moed "/hermetic/el1.bin" #f 0 'q2-eora))
                         ((bk4 st4) (%attach-slab-bank! m nl ne hdim moed "/hermetic/el4.bin" #f 0 'q2-eora)))
              (try
                (let-values (((t1 l1 _sp1 _dp1 _pw1) (%run-batched-waves m bk1 B nw 1))
                             ((t4 l4 sp4 dp4 pw4)    (%run-batched-waves m bk4 B nw 4)))
                  (check (equal? t1 t4) => #t)
                  (check (andmap %f32vec-bit-equal? l1 l4) => #t)
                  (check sp4 => 3)
                  (check (fx>= dp4 (* nw (+ (* nl 3) 1))) => #t)
                  (check pw4 => (* nw nl))
                  ;; Strict 0 B / 0 I/O exact-window & async lookahead in elastic mode!
                  (let ((stats (physical-elastic-moe-store-stats st4)))
                    (check (cdr (assq 'exact-window-live-bytes stats)) => 0)
                    (check (cdr (assq 'async-lookahead-launches stats)) => 0)
                    (check (cdr (assq 'async-lookahead-commits stats)) => 0)))
                (finally
                  (physical-elastic-moe-store-close! st1)
                  (physical-elastic-moe-store-close! st4))))))))

    (test-case "overlapped async cold-ring lookahead enforces 0 B/0 I/O non-nominal gating, ABA stale-drop, and fail-closed seal rejection"
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 2) (ne 6) (hdim 32) (moed 32) (vsz 32)
                 (m  (%make-test-moe-model hdim moed 0 nl ne 2 vsz)))
            ;; A. Elastic (non-exact) mode => strictly 0 launches / 0 commits
            (let-values (((bk-el st-el) (%attach-slab-bank! m nl ne hdim moed "/hermetic/la-el.bin" #f 4 'cold-unloaded)))
              (try
                (check (physical-elastic-moe-start-async-lookahead! st-el bk-el 1 '(1 2) max-admit: 2) => #f)
                (check (physical-elastic-moe-await-async-lookahead! st-el) => 0)
                (let ((stats (physical-elastic-moe-store-stats st-el)))
                  (check (cdr (assq 'async-lookahead-launches stats)) => 0)
                  (check (cdr (assq 'exact-window-live-bytes stats)) => 0))
                (finally (physical-elastic-moe-store-close! st-el))))
            ;; B. Strict exact nominal vs pressure gating, normal commit, ABA stale-drop, and tamper rejection
            (let-values (((bk st) (%attach-slab-bank! m nl ne hdim moed "/hermetic/la-ex.bin" #t 4 'cold-unloaded)))
              (try
                ;; Pressure regime blocks async lookahead launch (0 B / 0 I/O)
                (set! (intent-moe-bank-coexist-regime bk) 'pressure-contract)
                (check (physical-elastic-moe-start-async-lookahead! st bk 1 '(1 2) max-admit: 2) => #f)
                ;; Nominal regime launches & commits 2 cold experts via disjoint secondary handle
                (set! (intent-moe-bank-coexist-regime bk) 'nominal)
                (let ((h (physical-elastic-moe-start-async-lookahead! st bk 1 '(1 2) max-admit: 2)))
                  (check (async-lookahead-handle? h) => #t)
                  (check (physical-elastic-moe-await-async-lookahead! st) => 2))
                (let ((stats (physical-elastic-moe-store-stats st)))
                  (check (cdr (assq 'async-lookahead-launches stats)) => 1)
                  (check (cdr (assq 'async-lookahead-commits stats)) => 2)
                  (check (cdr (assq 'exact-window-prefetches stats)) => 2))
                ;; ABA stale-drop: launch for (l=1, eid=3), mutate generation mid-flight, await rejects!
                (let ((h2 (physical-elastic-moe-start-async-lookahead! st bk 1 '(3) max-admit: 1))
                      (sl3 (physical-elastic-moe-slab-ref st 1 3)))
                  (check (async-lookahead-handle? h2) => #t)
                  (set! (physical-expert-slab-generation sl3) (fx+ (physical-expert-slab-generation sl3) 1))
                  (check (physical-elastic-moe-await-async-lookahead! st) => 0))
                (let ((stats (physical-elastic-moe-store-stats st)))
                  (check (fx>= (cdr (assq 'async-lookahead-stale-drops stats)) 1) => #t))
                ;; Fail-closed tamper rejection: corrupt cold byte for (l=1, eid=4)
                (let* ((sl4 (physical-elastic-moe-slab-ref st 1 4))
                       (off (physical-expert-slab-cold-offset sl4))
                       (dev (host-block-device-open "/hermetic/la-ex.bin" #f))
                       (bad (u8vector 255 255 255 255)))
                  (host-block-device-seek dev off 'set)
                  (host-block-device-write dev bad 0 4)
                  (host-block-device-close! dev)
                  (let ((h3 (physical-elastic-moe-start-async-lookahead! st bk 1 '(4) max-admit: 1)))
                    (check (async-lookahead-handle? h3) => #t)
                    (check (physical-elastic-moe-await-async-lookahead! st) => 0))
                  (let ((stats (physical-elastic-moe-store-stats st)))
                    (check (fx>= (cdr (assq 'async-lookahead-seal-drops stats)) 1) => #t)
                    (check (fx>= (cdr (assq 'seal-rejects stats)) 1) => #t)))
                (finally (physical-elastic-moe-store-close! st))))))))

    (test-case "live E2E layer-major batch with overlapped async l->l+1 lookahead preserves 0-ULP parity vs serial"
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 3) (ne 8) (hdim 64) (moed 64) (vsz 64) (B 6) (nw 3)
                 (m  (%make-test-moe-model hdim moed 0 nl ne 2 vsz)))
            (let-values (((bk1 st1) (%attach-slab-bank! m nl ne hdim moed "/hermetic/e2e-la1.bin" #t 6 'cold-unloaded))
                         ((bk4 st4) (%attach-slab-bank! m nl ne hdim moed "/hermetic/e2e-la4.bin" #t 6 'cold-unloaded)))
              (try
                ;; Seed predicted hints on bk4 only (overlapped async lookahead fires before each layer l)
                (let ((pv (intent-moe-bank-predicted-by-layer bk4)))
                  (let lp ((l 0))
                    (when (fx< l nl)
                      (vector-set! pv l '(1 2 3 4))
                      (lp (fx+ l 1)))))
                (let-values (((t1 l1 _sp1 _dp1 _pw1) (%run-batched-waves m bk1 B nw 1))
                             ((t4 l4 sp4 dp4 _pw4)   (%run-batched-waves m bk4 B nw 4)))
                  (check (equal? t1 t4) => #t)
                  (check (andmap %f32vec-bit-equal? l1 l4) => #t)
                  (check sp4 => 3)
                  (check (fx> dp4 0) => #t)
                  (let ((stats (physical-elastic-moe-store-stats st4)))
                    (check (fx> (cdr (assq 'async-lookahead-launches stats)) 0) => #t)
                    (check (fx> (cdr (assq 'async-lookahead-commits stats)) 0) => #t)))
                (finally
                  (physical-elastic-moe-store-close! st1)
                  (physical-elastic-moe-store-close! st4))))))))

    (test-case "unified Edvm interface exports overlapped async lookahead lifecycle and prototype capability"
      (let ((exports (.@ (.@ Edvm core) exports))
            (caps    (engine-capabilities PhysicalElasticMoeSlabProto.)))
        (check (procedure? (.@ exports physical-elastic-moe-start-async-lookahead!)) => #t)
        (check (procedure? (.@ exports physical-elastic-moe-await-async-lookahead!)) => #t)
        (check (and (memq 'overlapped-async-cold-ring-lookahead-lane caps) #t) => #t)))))
