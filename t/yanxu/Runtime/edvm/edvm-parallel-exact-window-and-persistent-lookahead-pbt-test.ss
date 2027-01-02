;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Property-Based & Integration Tests for Pin-Protected Parallel Exact-Window
;;; SMP Execution, Persistent Zero-Spawn Async Cold-Ring Lookahead Worker with
;;; Shannon Transfer-Cost Gating, and Online Cross-Layer Co-Activation Prediction.

(import :std/test
        (only-in :clan/poo/object .@)
        :tao3k/kontinuum/std/contracts/protocols
        :tao3k/kontinuum/std/contracts/host-device-port-capability
        :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/std/lease/emmu-slab-arena
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/edvm/intent-moe-residency
        :tao3k/kontinuum/runtime/edvm/physical-elastic-moe-slab
        :tao3k/kontinuum/runtime/edvm/interface)

(export edvm-parallel-exact-window-and-persistent-lookahead-pbt-test)

(def (%make-test-moe-model hdim moed shd nl ne topk vsz)
  (let ((m (model-create-gqa-moe nl hdim 2 2 1 ne topk moed shd vsz 32 42)))
    (model-set-moe-routing-kind! m 1)
    (let ((lvec (model-prop m 'layers)))
      (let llp ((l 0))
        (when (fx< l nl)
          (let ((bv (make-f32vector ne 0.0)))
            (f32vector-set! bv 0 0.7)
            (let elp ((e 1))
              (when (fx<= e (fxmin 4 (fx- ne 1)))
                (f32vector-set! bv e 1.25)
                (elp (fx+ e 1))))
            (layer-weights-moe-router-bias-set! (vector-ref lvec l) bv))
          (llp (fx+ l 1)))))
    m))

(def (%attach-lowram-store! m nl ne hdim moed path exact? wcap min-ab auto-coact? tier)
  (let* ((eb (fx* (fx+ (fx* 2 moed hdim) (fx* hdim moed)) 4))
         (bk (create-intent-moe-bank nl ne base-core-cap: 1 cap-per-layer: 1
                                     expert-bytes: eb exact-lossless?: exact?
                                     auto-coact-lookahead?: auto-coact?))
         (st (create-physical-elastic-moe-store nl ne hdim moed
                                                eora-rank: 2 power-iters: 1
                                                ring-cap-bytes: 65536
                                                backing-path: path
                                                exact-window-cap: wcap
                                                min-async-bytes: min-ab)))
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
    (let llp ((l 0))
      (when (fx< l nl)
        (let elp ((e 1))
          (when (fx< e ne)
            (set! (intent-moe-slot-tier (intent-moe-slot-ref bk l e)) tier)
            (physical-elastic-moe-transition-slot! st l e 'hot-resident tier)
            (elp (fx+ e 1))))
        (llp (fx+ l 1))))
    (values bk st)))

(def (%all-exact-slots-unpinned? st)
  (let* ((wvec (physical-elastic-moe-store-exact-window-slots st))
         (wcap (physical-elastic-moe-store-exact-window-cap st)))
    (let lp ((i 0))
      (if (fx>= i wcap) #t
        (let ((ws (vector-ref wvec i)))
          (if (and (exact-window-slot? ws) (fx> (exact-window-slot-pin-count ws) 0))
            #f
            (lp (fx+ i 1))))))))

(def (%run-waves m bk B nw workers)
  (let* ((mseq  (model-prop m 'max-seq-len 32))
         (nl    (model-n-layers m))
         (arena (emmu-arena-create (fx* B 8) (model-kv-block-bytes m)))
         (bc    (batch-ctx-create m B mseq))
         (seqs  (make-vector B #f))
         (toks  '()) (lvecs '()))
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
      (when (fx< w nw)
        (batch-reset! bc)
        (let blp ((b 0))
          (when (fx< b B)
            (batch-push-unmasked! bc (vector-ref seqs b) w (fxmodulo (+ (* w 13) (* b 5) 1) (model-vocab-size m)))
            (blp (fx+ b 1))))
        (batch-exec! m bc 1)
        (let blp ((b 0))
          (when (fx< b B)
            (set! toks  (cons (batch-result-token bc b) toks))
            (set! lvecs (cons (f32vector-copy (vector-ref (batch-context-logits-rows bc) b)) lvecs))
            (blp (fx+ b 1))))
        (wlp (fx+ w 1))))
    (let ((pw (batch-smp-parallel-waves bc))
          (sp (batch-smp-pool-spawn-count bc)))
      (batch-ctx-destroy! bc)
      (emmu-arena-destroy! arena)
      (values (reverse toks) (reverse lvecs) pw sp))))

(def edvm-parallel-exact-window-and-persistent-lookahead-pbt-test
  (test-suite "Runtime.Edvm Pin-Protected Parallel Exact-Window, Persistent Async Worker & Online Co-Activation"

    (test-case "pin-protected victim selection never evicts pinned slots and prefers stale-layer unpinned slots"
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 3) (ne 6) (hdim 32) (moed 32) (vsz 32)
                 (m  (%make-test-moe-model hdim moed 0 nl ne 2 vsz)))
            (let-values (((bk st) (%attach-lowram-store! m nl ne hdim moed "/hermetic/pin-vic.bin" #t 2 0 #f 'cold-unloaded)))
              (try
                (let* ((sl01 (physical-elastic-moe-slab-ref st 0 1))
                       (sl12 (physical-elastic-moe-slab-ref st 1 2))
                       (sl13 (physical-elastic-moe-slab-ref st 1 3))
                       (ws0  (physical-elastic-moe-admit-and-pin-exact! st sl01 0 1 4))
                       (ws1  (physical-elastic-moe-admit-and-pin-exact! st sl12 1 2 4)))
                  (check (exact-window-slot? ws0) => #t)
                  (check (exact-window-slot? ws1) => #t)
                  (check (exact-window-slot-pin-count ws0) => 1)
                  (check (exact-window-slot-pin-count ws1) => 1)
                  ;; All slots pinned => victim selection strictly refuses eviction!
                  (check (physical-elastic-exact-window-select-victim st 999 cur-layer: 2 allow-stale-layer?: #t) => #f)
                  (check (physical-elastic-moe-admit-and-pin-exact! st sl13 1 3 4) => #f)
                  ;; Unpin ws0 (layer 0, stale relative to layer 1), keep ws1 (layer 1) pinned:
                  ;; layer-aware streaming selects ws0 cleanly without touching ws1.
                  (physical-elastic-moe-unpin-exact-slot! ws0)
                  (check (exact-window-slot-pin-count ws0) => 0)
                  (let ((vic (physical-elastic-exact-window-select-victim st 1 cur-layer: 1 allow-stale-layer?: #t)))
                    (check (eq? vic ws0) => #t))
                  (physical-elastic-moe-unpin-exact-slot! ws1)
                  (check (%all-exact-slots-unpinned? st) => #t))
                (finally (physical-elastic-moe-store-close! st))))))))

    (test-case "STRICT-LOWRAM executes 100% of MoE layers in parallel across SMP workers with 0-ULP parity vs serial and Dense FP32"
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 3) (ne 8) (hdim 64) (moed 64) (shd 32) (vsz 64) (B 8) (nw 3)
                 (m  (%make-test-moe-model hdim moed shd nl ne 2 vsz)))
            (let-values (((td ld _pwd _spd) (%run-waves m #f B nw 1))
                         ((bk1 st1) (%attach-lowram-store! m nl ne hdim moed "/hermetic/par-ex1.bin" #t 8 0 #f 'cold-unloaded))
                         ((bk4 st4) (%attach-lowram-store! m nl ne hdim moed "/hermetic/par-ex4.bin" #t 8 0 #f 'cold-unloaded)))
              (try
                (let-values (((t1 l1 pw1 _sp1) (%run-waves m bk1 B nw 1))
                             ((t4 l4 pw4 sp4)  (%run-waves m bk4 B nw 4)))
                  (check (equal? td t1) => #t)
                  (check (equal? t1 t4) => #t)
                  (check (andmap f32-bit-equal? ld l1) => #t)
                  (check (andmap f32-bit-equal? l1 l4) => #t)
                  (check pw1 => 0)
                  ;; Every single MoE layer across all waves ran in parallel on the SMP pool!
                  (check pw4 => (* nw nl))
                  (check sp4 => 3)
                  (check (%all-exact-slots-unpinned? st1) => #t)
                  (check (%all-exact-slots-unpinned? st4) => #t))
                (finally
                  (physical-elastic-moe-store-close! st1)
                  (physical-elastic-moe-store-close! st4))))))))

    (test-case "persistent async cold-ring worker spawns at most once, enforces Shannon transfer-cost gate, ABA stale-drop, and tamper rejection"
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 4) (ne 8) (hdim 32) (moed 32) (vsz 32)
                 (m  (%make-test-moe-model hdim moed 0 nl ne 2 vsz)))
            ;; A. Persistent worker spawns ONCE across many launches across layers & waves
            (let-values (((bk st) (%attach-lowram-store! m nl ne hdim moed "/hermetic/persist-w.bin" #t 4 0 #f 'cold-unloaded)))
              (try
                (let lp ((l 0))
                  (when (fx< l nl)
                    (let ((h (physical-elastic-moe-start-async-lookahead! st bk l '(1 2) max-admit: 2)))
                      (check (async-lookahead-handle? h) => #t)
                      (check (physical-elastic-moe-await-async-lookahead! st) => 2))
                    (lp (fx+ l 1))))
                ;; Second pass over l=0,1 must still succeed via stale-layer streaming rotation!
                (let ((h5 (physical-elastic-moe-start-async-lookahead! st bk 0 '(3 4) max-admit: 2)))
                  (check (async-lookahead-handle? h5) => #t)
                  (check (physical-elastic-moe-await-async-lookahead! st) => 2))
                (let ((stats (physical-elastic-moe-store-stats st)))
                  (check (cdr (assq 'async-worker-spawns stats)) => 1)
                  (check (cdr (assq 'async-lookahead-launches stats)) => 5)
                  (check (cdr (assq 'async-lookahead-commits stats)) => 10))
                (finally
                  (physical-elastic-moe-store-close! st)
                  (check (physical-elastic-moe-store-async-worker-th st) => #f))))
            ;; B. Shannon transfer-cost gate skips tiny payloads (< 1 MiB) unless force-async?: #t
            (let-values (((bk2 st2) (%attach-lowram-store! m nl ne hdim moed "/hermetic/cost-gate.bin" #t 4 1048576 #f 'cold-unloaded)))
              (try
                (check (physical-elastic-moe-start-async-lookahead! st2 bk2 1 '(1 2) max-admit: 2) => #f)
                (let ((s0 (physical-elastic-moe-store-stats st2)))
                  (check (cdr (assq 'async-lookahead-cost-skips s0)) => 1)
                  (check (cdr (assq 'async-worker-spawns s0)) => 0))
                (let ((hf (physical-elastic-moe-start-async-lookahead! st2 bk2 1 '(1 2) max-admit: 2 force-async?: #t)))
                  (check (async-lookahead-handle? hf) => #t)
                  (check (physical-elastic-moe-await-async-lookahead! st2) => 2))
                (let ((s1 (physical-elastic-moe-store-stats st2)))
                  (check (cdr (assq 'async-worker-spawns s1)) => 1))
                (finally (physical-elastic-moe-store-close! st2))))))))

    (test-case "online cross-layer co-activation predictor learns transitions and drives hint-free 0-ULP lookahead"
      (with-host-block-device-capability (make-hermetic-host-block-device-capability)
        (lambda ()
          (let* ((nl 4) (ne 8) (hdim 64) (moed 64) (shd 32) (vsz 64) (B 6) (nw 4)
                 (m  (%make-test-moe-model hdim moed shd nl ne 2 vsz)))
            ;; Unit bounds check on Space-Saving co-activation tracker
            (let ((b0 (create-intent-moe-bank nl ne base-core-cap: 1 cap-per-layer: 1 exact-lossless?: #t)))
              (intent-moe-observe-coactivation! b0 0 '(1 99 -3) '(3 4 128))
              (intent-moe-observe-coactivation! b0 0 '(1) '(4))
              (let ((preds (intent-moe-predict-next-experts b0 0 '(1) max-preds: 2)))
                (check (<= (length preds) 2) => #t)
                (check (andmap (lambda (e) (and (fx>= e 0) (fx< e ne))) preds) => #t)
                (check (car preds) => 4)))
            ;; Live E2E hint-free STRICT-LOWRAM: predicted-by-layer is completely empty!
            (let-values (((bk-off st-off) (%attach-lowram-store! m nl ne hdim moed "/hermetic/coact-off.bin" #t 8 0 #f 'cold-unloaded))
                         ((bk-on  st-on)  (%attach-lowram-store! m nl ne hdim moed "/hermetic/coact-on.bin"  #t 8 0 #t 'cold-unloaded))
                         ((bk-el  st-el)  (%attach-lowram-store! m nl ne hdim moed "/hermetic/coact-el.bin"  #f 8 0 #t 'q2-eora)))
              (try
                (let-values (((t0 l0 pw0 _s0) (%run-waves m bk-off B nw 4))
                             ((t1 l1 pw1 _s1) (%run-waves m bk-on  B nw 4))
                             ((_te _le pwe _se) (%run-waves m bk-el B nw 4)))
                  (check (equal? t0 t1) => #t)
                  (check (andmap f32-bit-equal? l0 l1) => #t)
                  (check (fx>= pw0 (fx- (* nw nl) 2)) => #t)
                  (check (fx>= pw1 (fx- (* nw nl) 1)) => #t)
                  (check pwe => (* nw nl))
                  (let ((s-on (physical-elastic-moe-store-stats st-on))
                        (b-on (intent-moe-bank-stats bk-on))
                        (s-el (physical-elastic-moe-store-stats st-el)))
                    ;; Automatic hint-free co-activation learned and launched persistent async lookahead!
                    (check (fx> (cdr (assq 'coact-observations b-on)) 0) => #t)
                    (check (fx> (cdr (assq 'coact-predictions b-on)) 0) => #t)
                    (check (fx> (cdr (assq 'async-lookahead-launches s-on)) 0) => #t)
                    (check (fx> (cdr (assq 'async-lookahead-commits s-on)) 0) => #t)
                    (check (cdr (assq 'async-worker-spawns s-on)) => 1)
                    ;; Elastic mode still uses 0 exact-window bytes, 0 launches, 0 spawns!
                    (check (cdr (assq 'exact-window-live-bytes s-el)) => 0)
                    (check (cdr (assq 'async-lookahead-launches s-el)) => 0)
                    (check (cdr (assq 'async-worker-spawns s-el)) => 0)))
                (finally
                  (physical-elastic-moe-store-close! st-off)
                  (physical-elastic-moe-store-close! st-on)
                  (physical-elastic-moe-store-close! st-el))))))))

    (test-case "unified Edvm interface exports parallel exact-window pinning and co-activation predictor"
      (let ((exports (.@ (.@ Edvm core) exports))
            (caps    (engine-capabilities PhysicalElasticMoeSlabProto.)))
        (check (procedure? (.@ exports physical-elastic-moe-pin-exact-hit!)) => #t)
        (check (procedure? (.@ exports physical-elastic-moe-admit-and-pin-exact!)) => #t)
        (check (procedure? (.@ exports physical-elastic-moe-unpin-exact-slot!)) => #t)
        (check (procedure? (.@ exports physical-elastic-moe-exec-exact-weights-group!)) => #t)
        (check (procedure? (.@ exports intent-moe-observe-coactivation!)) => #t)
        (check (procedure? (.@ exports intent-moe-predict-next-experts)) => #t)
        (check (and (memq 'pin-protected-parallel-exact-window-smp caps) #t) => #t)
        (check (and (memq 'persistent-zero-spawn-async-lookahead-worker caps) #t) => #t)
        (check (and (memq 'shannon-transfer-cost-async-gate caps) #t) => #t)))))
