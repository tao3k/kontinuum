;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Profile-Driven Tile Dispatch Facade (`runtime/decode/graph-dispatch-spec.ss`).
;;;
;;; Thin control-plane adapter bridging binary graph wire-dtype headers into
;;; the formal `UnifiedTileEngine.` (`roofline-tile-engine` /
;;; `pareto-roofline-sram-occupancy-solver`), parameterized strictly by the
;;; active `AcceleratorProfileContract` JSON profile and exact graph `(N, K)`
;;; tensor geometry. ZERO hardcoded hardware thresholds, ZERO model-specific
;;; dimensions, ZERO FFI, ZERO vendor syntax.

(import (only-in :clan/poo/object .@ object-revision)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        "platform-profile.ss"
        "epistemic-wave-governor.ss"
        "unified-wave-compiler.ss")

(export
  plan-name
  plan-rpt
  plan-gy
  plan-tg
  plan-tm
  spec-gemv-b1-name
  spec-qmm-plan
  spec-glu-plan
  spec-hc-down-plan
  spec-hc-up-plan
  spec-shexp-down-plan
  spec-lmhead-q6k-plan
  spec-moe-gu-fast-name
  spec-moe-dn-fast-name
  spec-moe-gu-sx-name
  spec-moe-dn-sx-name
  spec-moe-gu-camx-name
  spec-moe-dn-camx-name
  flush-graph-dispatch-spec-cache!
  graph-dispatch-spec-cache-stats)

(def (plan-name p) (car p))
(def (plan-rpt  p) (cadr p))
(def (plan-gy   p) (caddr p))
(def (plan-tg   p) (cadddr p))
(def (plan-tm   p) (car (cddddr p)))

(def (%plan->tuple sol)
  (and sol
       (list (tile-dispatch-plan-pso-name sol)
             (tile-dispatch-plan-rows-per-tg sol)
             (tile-dispatch-plan-grid-y sol)
             (tile-dispatch-plan-tg-threads sol)
             (tile-dispatch-plan-tile-m sol))))

(def %graph-dispatch-spec-memo (create-shape-plan-memo 'graph-dispatch-spec-memo))

(def (flush-graph-dispatch-spec-cache!)
  (flush-tile-dispatch-cache!)
  (shape-plan-memo-bump-rev! %graph-dispatch-spec-memo))

(def (graph-dispatch-spec-cache-stats)
  (shape-plan-memo-stats %graph-dispatch-spec-memo))

(def (%solve-wire-op op-kind dtype-or-id B N K sxhalf? profile)
  (let* ((prof  (or profile (active-accelerator-profile)))
         (dt    (ggml-wire-dtype->symbol dtype-or-id))
         (b-cls (cond ((fx<= B 0) B)
                      ((fx<= B +uwc-max-hardware-batch+) (dyadic-batch-class B))
                      (else +uwc-max-hardware-batch+)))
         (key   (list (.@ prof name) (object-revision prof) op-kind dt b-cls N K (if sxhalf? #t #f)))
         (base  (shape-plan-memo-get-or-solve!
                  %graph-dispatch-spec-memo
                  key
                  (lambda ()
                    (%plan->tuple
                      (solve-tile-dispatch-plan prof op-kind dt b-cls N K sxhalf? #t))))))
    (and base
         (let* ((tm (plan-tm base))
                (gy (uwc-ceil-div B tm)))
           (if (fx= gy (plan-gy base))
             base
             (list (plan-name base) (plan-rpt base) gy (plan-tg base) tm))))))

(def (spec-qmm-plan dtype-or-id (eff-B : :fixnum) (sxhalf? #t)
                    (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (%solve-wire-op 'linear dtype-or-id eff-B N K sxhalf? profile))

(def (spec-glu-plan dtype-or-id (B : :fixnum) (sxhalf? #t)
                    (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (%solve-wire-op 'gated-linear-unit dtype-or-id B N K sxhalf? profile))

(def (spec-hc-down-plan dtype-or-id (B : :fixnum) (sxhalf? #t)
                        (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (%solve-wire-op 'hyperconnection-down dtype-or-id B N K sxhalf? profile))

(def (spec-hc-up-plan dtype-or-id (B : :fixnum) (sxhalf? #t)
                      (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (%solve-wire-op 'hyperconnection-up dtype-or-id B N K sxhalf? profile))

(def (spec-shexp-down-plan dtype-or-id (B : :fixnum) (sxhalf? #t)
                           (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (%solve-wire-op 'shared-expert-down dtype-or-id B N K sxhalf? profile))

(def (spec-lmhead-q6k-plan dtype-or-id (B : :fixnum) (sxhalf? #t)
                           (V : :fixnum := 65536) (H : :fixnum := 1024) (profile #f))
  (%solve-wire-op 'lm-head dtype-or-id B V H sxhalf? profile))

(def (spec-moe-gu-fast-name (split? : :boolean) dtype-or-id)
  (let ((dt (ggml-wire-dtype->symbol dtype-or-id)))
    (cond
      ((and (not split?) (eq? dt 'q4_0))   "mg_moe_gu_fast_q4_0")
      ((and split?       (eq? dt 'iq4_xs)) "mg_moe_gu_fast_iq4xs")
      (else #f))))

(def (spec-moe-dn-fast-name dtype-or-id)
  (case (ggml-wire-dtype->symbol dtype-or-id)
    ((q4_0) "mg_moe_dn_fast_q4_0")
    ((q4_k) "mg_moe_dn_fast_q4_k")
    (else #f)))

(def (spec-moe-gu-sx-name (split? : :boolean) dtype-or-id)
  (let ((dt (ggml-wire-dtype->symbol dtype-or-id)))
    (cond
      ((and (not split?) (eq? dt 'q4_0))   "mg_moe_gu_sx_q4_0")
      ((and split?       (eq? dt 'iq4_xs)) "mg_moe_gu_sx_iq4xs")
      (else #f))))

(def (spec-moe-dn-sx-name dtype-or-id)
  (case (ggml-wire-dtype->symbol dtype-or-id)
    ((q4_0) "mg_moe_dn_sx_q4_0")
    ((q4_k) "mg_moe_dn_sx_q4_k")
    (else #f)))

(def (spec-moe-gu-camx-name (split? : :boolean) dtype-or-id
                            (B : :fixnum := 16) (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (let ((dt (ggml-wire-dtype->symbol dtype-or-id)))
    (and (or (and (not split?) (eq? dt 'q4_0)) (and split? (eq? dt 'iq4_xs)))
         (solve-moe-hot-tile-name (or profile (active-accelerator-profile)) 'moe-gate-up dt B N K #t))))

(def (spec-moe-dn-camx-name dtype-or-id
                            (B : :fixnum := 16) (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (solve-moe-hot-tile-name (or profile (active-accelerator-profile))
                           'moe-down (ggml-wire-dtype->symbol dtype-or-id) B N K #t))

(def (spec-gemv-b1-name dtype-or-id)
  (case (ggml-wire-dtype->symbol dtype-or-id)
    ((q4_0) "mg_gemv_q4_0") ((q8_0) "mg_gemv_q8_0") ((q4_k) "mg_gemv_q4_k")
    ((q5_k) "mg_gemv_q5_k") ((q6_k) "mg_gemv_q6_k") ((bf16) "mg_gemv_bf16")
    (else   "mg_gemv_f32")))
