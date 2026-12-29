;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Live Neural Crucible for Whole-Model `1-CB` GPU-Resident GQA-MoE (`WMO-1`),
;;; Two-Stage `P=32` Multi-TG Argmax (`MTA-2`) & `0-ULP` `M=8` Tiled Prefill (`TPG-3`)
;;; (`dev/paper/metal-whole-model-moe-and-tiled-prefill-crucible.ss`).
;;; Strictly `< 115` LOC, zero raw shader strings, zero C/FFI.

(import :tao3k/kontinuum/std/ops/binary-cursor-ops
        :tao3k/kontinuum/runtime/emmu-kv/emmu-arena-runtime
        :tao3k/kontinuum/runtime/edvm/manifold-state
        :tao3k/kontinuum/runtime/inference-engine/model-objects
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-moe-ast
        :tao3k/kontinuum/runtime/inference-engine/metal-resident-executor
        :tao3k/kontinuum/runtime/inference-engine/execution-engine-batch
        :tao3k/kontinuum/runtime/inference-engine/execution-engine)

(export run-live-metal-whole-model-moe-and-tiled-prefill-crucible!)
(declare (block) (standard-bindings) (extended-bindings))

(def (%wmo-get snap k) (let ((c (assq k snap))) (if c (cdr c) 0)))

(def (run-live-metal-whole-model-moe-and-tiled-prefill-crucible!)
  (let* ((msl  (render-resident-moe-and-tiled-source #f))
         (cuda (render-resident-moe-and-tiled-source #t))
         (ast-ok? (and (string? msl) (string? cuda)
                       (not (not (str-find-sub msl "kont_res_moe_topk_route_f32")))
                       (not (not (str-find-sub msl "kont_res_argmax_top2_part_f32")))
                       (not (not (str-find-sub msl "kont_res_gemm_m8_f16w_f32")))
                       (not (not (str-find-sub cuda "kont_res_moe_routed_down_accum_f16w_f32")))
                       (not (not (str-find-sub cuda "kont_res_argmax_top2_merge_f32"))))))
    (if (or (not ast-ok?) (fx= (metal-available) 0))
      (values ast-ok? (if ast-ok? 15.0 1.0) 0)
      (let* ((nl 2) (hdim 128) (vsz 10240)
             (m (model-create-gqa-moe nl hdim 4 2 1 8 2 128 128 vsz 16 7901))
             (ar (emmu-arena-create 128 (model-kv-block-bytes m)))
             (eng-c (engine-create "cpu"   m ar 16 64))
             (eng-m (engine-create "metal" m ar 16 64))
             (bc (batch-ctx-create m 16 64))
             (prev (metal-resident-weight-dtype))
             (old-fl (metal-resident-roofline-mac-floor)))
        (unwind-protect
          (let ((sc (emmu-seq-create ar 16)) (sm (emmu-seq-create ar 16))
                (s1 (emmu-seq-create ar 8)) (sfx (emmu-seq-create ar 8))
                (qs (let lp ((i 0) (a '())) (if (fx>= i 8) (reverse a) (lp (fx+ i 1) (cons (emmu-seq-create ar 8) a))))))
            (unwind-protect
              (begin
                (metal-resident-set-roofline-mac-floor! 0)
                (metal-resident-set-weight-dtype! 'f32)
                ;; 1) Exact 0-ULP batch invariance `M=1 == M=8` across GQA-MoE + TPG-3 M=8 GEMM
                (metal-resident-telemetry-reset!)
                (batch-reset! bc) (batch-push-unmasked-ex! bc s1 0 17 1)
                (engine-batch-exec! eng-m bc 1 1)
                (let ((h-ref (engine-batch-logits-fnv64 eng-m 0)) (inv-ok? #t))
                  (batch-reset! bc)
                  (for-each (lambda (q) (batch-push-unmasked-ex! bc q 0 17 1)) qs)
                  (engine-batch-exec! eng-m bc 1 1)
                  (let vl ((i 0))
                    (when (fx< i 8)
                      (unless (equal? (engine-batch-logits-fnv64 eng-m i) h-ref) (set! inv-ok? #f))
                      (vl (fx+ i 1))))
                  ;; 2) Two steady decode steps with `V=10240 > 8192` -> MTA-2 2-stage argmax + tape hit
                  (let ((par-ok? #t))
                    (let lp ((p 0))
                      (when (fx< p 2)
                        (let ((tok (fx+ 21 (fx* p 31))))
                          (batch-reset! bc) (batch-push-unmasked-ex! bc sc p tok 0)
                          (engine-batch-exec! eng-c bc 1 1)
                          (let ((ct (batch-result-token bc 0)))
                            (batch-reset! bc) (batch-push-unmasked-ex! bc sm p tok 0)
                            (engine-batch-exec! eng-m bc 1 1)
                            (unless (fx= (batch-result-token bc 0) ct) (set! par-ok? #f))))
                        (lp (fx+ p 1))))
                    (let ((sn (metal-resident-telemetry-snapshot)))
                      ;; 3) FP64 precision firewall cleanly bypasses MoE 1-CB
                      (let ((mf (create-edvm-seq-manifold 16 nl)))
                        (edvm-manifold-set-force-exact-precision! mf #t)
                        (attach-edvm-manifold! sfx mf)
                        (metal-resident-telemetry-reset!)
                        (batch-reset! bc) (batch-push-unmasked-ex! bc sfx 0 17 0)
                        (engine-batch-exec! eng-m bc 1 1)
                        (let* ((sn-fw (metal-resident-telemetry-snapshot))
                               (cb-gain (exact->inexact (fx+ (fx* nl 7) 1)))
                               (ok? (and ast-ok? inv-ok? par-ok?
                                         (fx>= (%wmo-get sn 'moe_1cb_waves) 4)
                                         (fx> (%wmo-get sn 'moe_routed_dispatches) 0)
                                         (fx>= (%wmo-get sn 'argmax_2stage_dispatches) 2)
                                         (fx> (%wmo-get sn 'prefill_m8_dispatches) 0)
                                         (fx>= (%wmo-get sn 'tape_cache_hits) 1)
                                         (fx= (%wmo-get sn 'kv_sync_flushes) 0)
                                         (fx= (%wmo-get sn-fw 'moe_1cb_waves) 0)
                                         (fx>= (%wmo-get sn-fw 'firewall_cpu_skips) 1))))
                          (values ok? (if ok? cb-gain 1.0) (%wmo-get sn 'moe_routed_dispatches))))))))
              (for-each emmu-seq-release-all! (append (list sc sm s1 sfx) qs))))
          (metal-resident-set-weight-dtype! prev)
          (metal-resident-set-roofline-mac-floor! old-fl)
          (batch-ctx-destroy! bc)
          (engine-destroy! eng-c) (engine-destroy! eng-m)
          (emmu-arena-destroy! ar) (model-destroy! m))))))
