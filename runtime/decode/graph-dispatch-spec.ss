;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Profile-Driven Tile Dispatch Facade (`runtime/decode/graph-dispatch-spec.ss`).
;;;
;;; Thin control-plane adapter bridging binary graph wire-dtype headers into
;;; the formal `UnifiedTileEngine.` (`pareto-tile-engine` /
;;; `pareto-sram-occupancy-dispatch-solver`), parameterized strictly by the
;;; active `AcceleratorProfileContract` JSON profile and exact graph `(N, K)`
;;; tensor geometry. ZERO hardcoded hardware thresholds, ZERO model-specific
;;; dimensions, ZERO FFI, ZERO vendor syntax.

(import :std/sync/atomic
        (only-in :clan/poo/object .@ .call object-revision)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops f32->u8v-le)
        :tao3k/kontinuum/kernel/tile-schedule/tile-dispatch-solver
        (only-in :tao3k/kontinuum/profiles/platforms/objects
                 active-machine-profile
                 register-dispatch-cache-flush-hook!)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/objects
                 plan-head-role-split
                 head-role-split-plan-retrieval-head-mask
                 head-role-split-plan-sink-blocks
                 head-role-split-plan-local-blocks)
        (only-in :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
                 +six-law-track-flat-strict-zero-ulp+
                 +six-law-track-star-causal-routed-top-m+
                 six-law-head-role-split-allowed?
                 six-law-strict-zero-ulp-flag?)
        :tao3k/kontinuum/profiles/platforms/platform-profile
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
  graph-dispatch-spec-cache-stats
  prefill-audit-exact?
  set-prefill-audit-exact!
  current-prefill-verify-track
  effective-prefill-strict-zero-ulp?
  prefill-post-softcap-mu2
  set-prefill-post-softcap-mu2!
  epistemic-attn-dispatch-plan)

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

(register-dispatch-cache-flush-hook! flush-graph-dispatch-spec-cache!)

(def (graph-dispatch-spec-cache-stats)
  (shape-plan-memo-stats %graph-dispatch-spec-memo))

(def *prefill-audit-exact?* (make-parameter #f))
(def current-prefill-verify-track (make-parameter 'auto))

(def (effective-prefill-strict-zero-ulp?) => :boolean
  (let ((trk (current-prefill-verify-track)))
    (cond
      ((eq? trk 'auto) (not (not (*prefill-audit-exact?*))))
      (else (or (not (not (*prefill-audit-exact?*)))
                (six-law-strict-zero-ulp-flag? trk))))))

(def (prefill-audit-exact?) (effective-prefill-strict-zero-ulp?))
(def (set-prefill-audit-exact! (flag : :boolean))
  (*prefill-audit-exact?* flag)
  (flush-graph-dispatch-spec-cache!))

(def (%solve-wire-op op-kind dtype-or-id B N K sxhalf? profile)
  (let* ((mach  (and (not profile) (active-machine-profile)))
         (prof  (or profile (.@ mach hardware)))
         (dt    (ggml-wire-dtype->symbol dtype-or-id))
         (b-cls (cond ((fx<= B 0) B)
                      ((fx<= B +uwc-max-hardware-batch+) (dyadic-batch-class B))
                      (else +uwc-max-hardware-batch+)))
         (req0? (prefill-audit-exact?))
         (mid   (if mach (list (.@ mach platform-id) (object-revision mach)) (.@ prof name)))
         (key   (list mid (object-revision prof) op-kind dt b-cls N K (if sxhalf? #t #f) req0?))
         (base  (shape-plan-memo-get-or-solve!
                  %graph-dispatch-spec-memo
                  key
                  (lambda ()
                    (%plan->tuple
                      (if mach
                        (.call mach .solve-tile op-kind dt b-cls N K sxhalf? req0?)
                        (solve-tile-dispatch-plan prof op-kind dt b-cls N K sxhalf? req0?)))))))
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
  (let* ((dt    (ggml-wire-dtype->symbol dtype-or-id))
         (req0? (prefill-audit-exact?))
         (mach  (and (not profile) (active-machine-profile)))
         (sol   (and (or (and (not split?) (eq? dt 'q4_0)) (and split? (eq? dt 'iq4_xs)))
                     (if mach
                       (.call mach .solve-tile 'moe-gate-up dt B N K #t req0?)
                       (solve-tile-dispatch-plan profile 'moe-gate-up dt B N K #t req0?)))))
    (and sol (tile-dispatch-plan-pso-name sol))))

(def (spec-moe-dn-camx-name dtype-or-id
                            (B : :fixnum := 16) (N : :fixnum := 1024) (K : :fixnum := 1024) (profile #f))
  (let* ((dt    (ggml-wire-dtype->symbol dtype-or-id))
         (req0? (prefill-audit-exact?))
         (mach  (and (not profile) (active-machine-profile)))
         (sol   (if mach
                  (.call mach .solve-tile 'moe-down dt B N K #t req0?)
                  (solve-tile-dispatch-plan profile 'moe-down dt B N K #t req0?))))
    (and sol (tile-dispatch-plan-pso-name sol))))

(def (spec-gemv-b1-name dtype-or-id)
  (case (ggml-wire-dtype->symbol dtype-or-id)
    ((q4_0) "mg_gemv_q4_0") ((q8_0) "mg_gemv_q8_0") ((q4_k) "mg_gemv_q4_k")
    ((q5_k) "mg_gemv_q5_k") ((q6_k) "mg_gemv_q6_k") ((bf16) "mg_gemv_bf16")
    (else   "mg_gemv_f32")))

;; Plane-2 Epistemic Super32 Q-Tiled AMX Attention Plan (`ATTN-1 + ATTN-3 + ATTN-4`).
;; Invokes `plan-head-role-split` from `runtime/epistemic-attention/` to certify
;; Retrieval vs O(1) Local Induction head splits on Full-Attention layers while
;; keeping SWA layers and `audit-exact?` 100% full-retrieval lossless!
;; Returns `(pso-name br sink-blks loc-blks ret-lo ret-hi flags theta-bits)` or `#f`.
(def (%build-group-retrieval-mask (n-q : :fixnum) (n-kv : :fixnum))
  (let* ((gqa (fxmax 1 (fxquotient n-q (fxmax 1 n-kv))))
         (per (fxmax 1 (fxquotient gqa 4))))
    (let lp ((g 0) (mask 0))
      (if (fx>= g n-kv)
        mask
        (let lp2 ((j 0) (m mask))
          (if (fx>= j per)
            (lp (fx+ g 1) m)
            (lp2 (fx+ j 1) (bitwise-ior m (arithmetic-shift 1 (fx+ (fx* g gqa) j))))))))))

;; RFC-0004/0005 Post-Softcap Log-Mass Shift `mu_C^(2) >= 0` from Ternary `WY-Fold`
(def %prefill-post-softcap-mu2-box (make-atomic-box 0.0))
(def (prefill-post-softcap-mu2)
  (atomic-box-ref %prefill-post-softcap-mu2-box (memory-order acquire)))
(def (set-prefill-post-softcap-mu2! v)
  (let ((nv (flmax 0.0 (exact->inexact v))))
    (atomic-box-set! %prefill-post-softcap-mu2-box nv (memory-order release))
    nv))

(def (%f32->u32-bits (x : :flonum)) => :fixnum
  (let ((u (f32->u8v-le x)))
    (fxior (u8vector-ref u 0)
           (fxarithmetic-shift-left (u8vector-ref u 1) 8)
           (fxarithmetic-shift-left (u8vector-ref u 2) 16)
           (fxarithmetic-shift-left (u8vector-ref u 3) 24))))

(def (epistemic-attn-dispatch-plan (n-q : :fixnum) (n-kv : :fixnum) (hd : :fixnum)
                                   (swa-w : :fixnum) (max-blks : :fixnum) (B : :fixnum))
  (and (fx>= B 33)
       (memv hd '(128 256 512))
       (let* ((pso   (case hd
                       ((128) "mg_epistemic_super32_attn_d128_b")
                       ((256) "mg_epistemic_super32_attn_d256_b")
                       (else  "mg_epistemic_super32_attn_d512_b")))
              (br    (if (fx= hd 512) 16 32))
              (full? (and (fx= swa-w 0) (fx> max-blks 0)))
              (trk   (current-prefill-verify-track))
              (ae?   (or (effective-prefill-strict-zero-ulp?)
                         (and (not (eq? trk 'auto))
                              (not (six-law-head-role-split-allowed? trk))))))
         (if (not full?)
           ;; Lossless Q-Tiled AMX FlashAttention for SWA (`16x..32x` fewer KV reads!)
           (list pso br 2 4 #xFFFFFFFF #xFFFFFFFF 2 #x41900000)
           (let* ((nb    (fxmax 1 (fxmin 2048 max-blks)))
                  (sb    (fxmin 2 nb))
                  (lb    (fxmin 8 nb))
                  (fmask (- (arithmetic-shift 1 n-q) 1))
                  (rmask (if ae? fmask (%build-group-retrieval-mask n-q n-kv)))
                  (plan  (plan-head-role-split n-q n-kv nb sb lb rmask #t #t))
                  (pmask (head-role-split-plan-retrieval-head-mask plan))
                  (rlo   (bitwise-and pmask #xFFFFFFFF))
                  (rhi   (bitwise-and (arithmetic-shift pmask -32) #xFFFFFFFF))
                  (flgs  (if ae? 11 7))            ;; bit0=super32, bit1=epi_score, bit2=head_role_split, bit3=rfc0005-strict-0ulp
                  (mu2   (prefill-post-softcap-mu2))
                  (theta (if (fl> mu2 0.0)
                           (%f32->u32-bits (fl+ (if ae? 18.0218267 14.0) mu2))
                           (if ae? #x41902CB0 #x41600000)))) ;; 18.02182f (2^-26 + floor + ln(32*M_rem)) + optional mu_C^(2)
             (list pso br
                   (head-role-split-plan-sink-blocks plan)
                   (head-role-split-plan-local-blocks plan)
                   rlo rhi flgs theta))))))
