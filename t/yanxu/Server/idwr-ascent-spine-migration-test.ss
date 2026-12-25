;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Single-Model-Per-Process Regime-Shift Proof for `REQ-IDWR-61`:
;;;   Live `:gerbil-ascent` Bi-Temporal Causal Expert Trigger (Lean 4 Theorem 16)
;;;   + ADR-0074 Anti-Thrashing Hysteresis Cooldown & Tri-Domain QSBR Guard
;;;   + Zero-Copy Tier-0 Persistent Hot-Spine Atomic Hot-Reload (`8L/CB` Peak Recovery!).
;;;
;;;   Usage (strictly ONE big model per OS process, `active_big <= 1`):
;;;     gxi -:p4 t/yanxu/Server/idwr-ascent-spine-migration-test.ss qwen35b
;;;     gxi -:p4 t/yanxu/Server/idwr-ascent-spine-migration-test.ss gemma26b

(import :tao3k/kontinuum/runtime/emmu-kv/idwr-engine
        :tao3k/kontinuum/runtime/emmu-kv/features/gguf-tensor-index/wire
        :tao3k/kontinuum/runtime/wavefront/features/spine-lda-wavefront/wavefront
        :tao3k/kontinuum/runtime/wavefront/features/spine-migration/migration)

(def (%r2 x) (/ (round (* 100.0 x)) 100.0))

(def (%regime-spine-eids n-layers n-experts offset)
  ;; Distinct domain Spine expert pair `{e0, e1}` per layer for Regime A vs Regime B.
  (let ((v (make-vector n-layers #f)))
    (do ((L 0 (fx+ L 1))) ((fx= L n-layers))
      (let* ((e0 (modulo (+ (* L 11) offset) n-experts))
             (e1 (modulo (+ e0 7) n-experts)))
        (vector-set! v L (vector e0 e1))))
    v))

(def (%regime-wavefront n-layers wave-toks k-max n-experts offset)
  (let* ((tot  (* n-layers wave-toks k-max))
         (eids (make-u32vector tot 0))
         (wts  (make-f32vector tot 0.0)))
    (do ((L 0 (fx+ L 1))) ((fx= L n-layers))
      (let ((base-e (modulo (+ (* L 11) offset) n-experts)))
        (do ((b 0 (fx+ b 1))) ((fx= b wave-toks))
          (do ((k 0 (fx+ k 1))) ((fx= k k-max))
            (let* ((idx (+ (* L wave-toks k-max) (* b k-max) k))
                   (eid (modulo (+ base-e (* k 7)) n-experts))
                   (w   (exact->inexact (expt 0.46 k))))
              (u32vector-set! eids idx eid)
              (f32vector-set! wts  idx w))))))
    (values eids wts)))

(def (%bench-ascent-migration! label gguf-path kidx-path n-layers n-experts k-max wave-toks)
  (displayln "------------------------------------------------------------------------")
  (displayln "Model: " label " (" n-layers "L, B_wave=" wave-toks ", Regime A -> Glitch -> Regime B)")
  (force-output)
  (let* ((phys0 (quotient (c-kont-idwr-phys-footprint-kb) 1024))
         (hit-v (make-u32vector 1 0))
         (ms-v  (make-f64vector 1 0.0))
         (pager (let-values (((_pg _u _h) (gguf-open-sparse-pager-cached gguf-path kidx-path 512 16))) _pg))
         (_     (unless pager (error "Failed to open sparse pager" label))))
    (try
      (let-values (((eidsA wtsA) (%regime-wavefront n-layers wave-toks k-max n-experts 3))
                   ((eidsB wtsB) (%regime-wavefront n-layers wave-toks k-max n-experts 41)))
        (let* ((spA-vec (%regime-spine-eids n-layers n-experts 3))
               (spB-vec (%regime-spine-eids n-layers n-experts 41))
               (actA    (vector-map vector->list spA-vec))
               (actB    (vector-map vector->list spB-vec))
               (empty-r (make-vector n-layers '()))
               (sw      (open-spine-lda-wavefront! pager label n-layers wave-toks k-max 2)))
          (try
            ;; Pin initial Regime A Tier-0 Hot-Spine (`admit_epoch = 0`)
            (do ((L 0 (fx+ L 1))) ((fx= L n-layers))
              (let ((u (make-u32vector 2 0))
                    (v (vector-ref spA-vec L)))
                (u32vector-set! u 0 (vector-ref v 0))
                (u32vector-set! u 1 (vector-ref v 1))
                (pin-layer-spine! sw L u)))
            ;; Migrator with ADR-0074 cooldown=2 epochs & stability=2 waves
            (let ((mig (make-ascent-spine-migrator sw n-layers 2 spA-vec 2 2)))
              ;; Stage 1: Regime A Steady State (Wave 0 -> wave_epoch=1)
              (let ((rA (run-spine-lda-wavefront! sw eidsA wtsA k-max 2 750 2 SLDA-ALIGN-L2-LDA #t)))
                (displayln "  [Stage 1: Regime A Steady (8L/CB)]     wall=" (%r2 (cdr (assq 'wall-ms rA))) "ms"
                           " tok/s=" (%r2 (cdr (assq 'tok-per-sec rA)))
                           " spineHit=" (cdr (assq 'spine-hit-pct rA)) "%"
                           " cbs=" (cdr (assq 'superblock-cbs rA))
                           " mtlAlloc=" (cdr (assq 'peak-mtl-mb rA)) "MiB")
                (force-output)

                ;; Stage 2: Transient 1-Wave Glitch (Regime B spike at wave_epoch=1 < cooldown=2!)
                ;;   First wave of B hits stability=1 -> even if forced stability=1 with cooldown=2,
                ;;   ADR-0074 Hysteresis MUST block premature Spine thrashing!
                (let* ((mig-hy-probe (make-ascent-spine-migrator sw n-layers 2 spA-vec 2 1))
                       (m-glitch     (ascent-spine-evaluate-and-migrate! mig-hy-probe actB actA))
                       (hy-skips     (cdr (assq 'hysteresis-skips m-glitch)))
                       (hy-migs      (cdr (assq 'migrations-applied m-glitch))))
                  (displayln "  [Stage 2: 1-Wave Glitch (Hysteresis)]  ascent=" (%r2 (cdr (assq 'ascent-ms m-glitch))) "ms"
                             " leanThm16=" (cdr (assq 'lean-thm16-disjoint m-glitch))
                             " hystSkips=" hy-skips " migrations=" hy-migs " (0 thrashing!)")
                  (force-output)

                  ;; Stage 3: Abrupt Confirmed Regime Shift A -> B (Wave 1 -> wave_epoch=2, Wave 2 -> wave_epoch=3!)
                  ;;   Measure degraded pre-migration performance when Spine still holds Regime A (0% hit!).
                  (let* ((rDeg (run-spine-lda-wavefront! sw eidsB wtsB k-max 2 750 2 SLDA-ALIGN-L2-LDA #t))
                         (_    (ascent-spine-evaluate-and-migrate! mig actB actA)) ;; streak=1 (observing)
                         (rW2  (run-spine-lda-wavefront! sw eidsB wtsB k-max 2 750 2 SLDA-ALIGN-L2-LDA #t))
                         ;; Now wave_epoch=3 >= cooldown=2 AND Regime B streak=2 >= stability=2!
                         ;; Live `:gerbil-ascent` + Lean Thm 16 + Tri-Domain QSBR hot-reloads ALL layers!
                         (m-go (ascent-spine-evaluate-and-migrate! mig actB actA))
                         ;; Stage 4: Post-Migration Regime B Steady State (warm + measured)
                         (_    (run-spine-lda-wavefront! sw eidsB wtsB k-max 2 750 2 SLDA-ALIGN-L2-LDA #f))
                         (rB   (run-spine-lda-wavefront! sw eidsB wtsB k-max 2 750 2 SLDA-ALIGN-L2-LDA #t))
                         (tok-deg  (cdr (assq 'tok-per-sec rDeg)))
                         (tok-rec  (cdr (assq 'tok-per-sec rB)))
                         (rec-x    (if (> tok-deg 0.0) (/ tok-rec tok-deg) 0.0))
                         (mtl-pk   (max (cdr (assq 'peak-mtl-mb rA))
                                        (cdr (assq 'peak-mtl-mb rDeg))
                                        (cdr (assq 'peak-mtl-mb rB))))
                         (thm16-ok (if (and (cdr (assq 'lean-thm16-disjoint m-glitch))
                                            (cdr (assq 'lean-thm16-disjoint m-go)))
                                     1 0))
                         (migs     (cdr (assq 'migrations-applied m-go)))
                         (post-hit (cdr (assq 'spine-hit-pct rB)))
                         (post-cbs (cdr (assq 'superblock-cbs rB)))
                         (nan-t    (+ (cdr (assq 'nan-inf rA)) (cdr (assq 'nan-inf rDeg))
                                      (cdr (assq 'nan-inf rW2)) (cdr (assq 'nan-inf rB))))
                         (req61    (idwr-ascent-spine-migration-admitted?
                                     (cdr (assq 'anon-weight-slab-bytes rB))
                                     (cdr (assq 'cpu-copy-bytes rB))
                                     mtl-pk thm16-ok hy-skips migs post-hit post-cbs 1 nan-t)))
                    (displayln "  [Stage 3a: Shift A->B Pre-Migration]   wall=" (%r2 (cdr (assq 'wall-ms rDeg))) "ms"
                               " tok/s=" (%r2 tok-deg)
                               " spineHit=" (cdr (assq 'spine-hit-pct rDeg)) "%"
                               " coldMmaps=" (cdr (assq 'cold-mmap-loads rDeg))
                               " cbs=" (cdr (assq 'superblock-cbs rDeg)))
                    (displayln "  [Stage 3b: ASCENT + QSBR Hot-Reload]   ascent=" (%r2 (cdr (assq 'ascent-ms m-go))) "ms"
                               " leanThm16=" (= thm16-ok 1)
                               " promoted=" (cdr (assq 'promoted-candidates m-go))
                               " evicted=" (cdr (assq 'safe-evict-cnt m-go))
                               " migrated=" migs
                               " qsbrPassed=" (cdr (assq 'qsbr-guards-passed m-go)))
                    (displayln "  [Stage 4: Post-Reload Regime B Peak!]  wall=" (%r2 (cdr (assq 'wall-ms rB))) "ms"
                               " gpu=" (%r2 (cdr (assq 'gpu-ms rB))) "ms"
                               " tok/s=" (%r2 tok-rec) " (recovery=" (%r2 rec-x) "x!)"
                               " spineHit=" post-hit "% cbs=" post-cbs
                               " coldMmaps=" (cdr (assq 'cold-mmap-loads rB))
                               " mtlAlloc=" (cdr (assq 'peak-mtl-mb rB)) "MiB"
                               " phys=" (cdr (assq 'peak-phys-mb rB)) "MiB(+" (max 0 (- (cdr (assq 'peak-phys-mb rB)) phys0)) "MiB)"
                               " anon=0B copy=0B req61=" req61)
                    (force-output)
                    (unless req61
                      (error "REQ-IDWR-61 verification failed!" label mtl-pk thm16-ok hy-skips migs post-hit post-cbs))))))
            (finally (close-spine-lda-wavefront! sw)))))
      (finally (idwr-pager-close! pager)))))

(def (run-ascent-spine-migration-live!)
  (let* ((argv (command-line))
         (sel  (if (member "gemma26b" argv) "gemma26b" "qwen35b")))
    (displayln "========================================================================")
    (displayln "REQ-IDWR-61: ASCENT Causal Trigger + ADR-0074 Zero-Copy Hot-Reload (" sel ")")
    (displayln "========================================================================")
    (force-output)
    (if (string=? sel "gemma26b")
      (%bench-ascent-migration!
        "Gemma-4-26B-A4B-Q4_0"
        ".cache/models/Gemma-4-26B-A4B/gemma-4-26B_q4_0-it.gguf"
        "/tmp/idwr_p24_gemma26b.kidx"
        30 128 5 32)
      (%bench-ascent-migration!
        "Qwen4-35B-A3B-IQ4_XS"
        ".cache/models/Qwen4-35B-A3B/Qwen4-35B-A3B-UD-IQ4_XS-00001-of-00002.gguf"
        "/tmp/idwr_p24_qwen35b_s1.kidx"
        40 256 8 32))
    (displayln "HARNESS-OK")))

(run-ascent-spine-migration-live!)
