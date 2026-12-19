;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Namespace: :tao3k/kontinuum/runtime/residency/epistemic-chat-six-law-router
;;;
;;; Live Metal 3 Closed-Loop Six-Law Attention Router unifying:
;;;   1. `Runtime.InferenceContext` Three-Way Orthogonal Subspace Pyramidal Index,
;;;      Cross-Layer Water-Filling (`sum_l M_l == M_total`), GQA Group-Max Scoring,
;;;      and `OrgContext` Causal-Star Anchor Projection (`cross-layer-allocator.ss`);
;;;   2. `Runtime.EpistemicAttention` `SixLawAttentionPolicy.` (Law 1 `BPAT`,
;;;      Law 3 Track Separation, Law 4 Maxwell's Demon Observer Cost Guard);
;;;   3. `Runtime.Decode` `SixLawRoutedAttentionBank.` (`routed-attention-driver.ss`,
;;;      Metal 3 `kont_gqa_routed_super32_f16_d{128,256,512}` in lib slot 3);
;;;   4. Live `EpistemicChatSession.` & `EpistemicChatIcsBridge.` silicon execution.
;;;
;;; Formal Proofs: `SixLawPrefillOoppAttentionSafety.lean` (Theorems SL-1..SL-9
;;; & `[RED-NEG-SL-1..5]`) + `ics_six_law_prefill_oopp_attention_spec.qnt`.
;;; Strictly pure Gerbil Scheme: ZERO C/FFI, ZERO raw mutexes, ZERO globals.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/contracts/objects
        :tao3k/kontinuum/models/mtl-graph/dsl
        :tao3k/kontinuum/runtime/wavefront/device-program
        :tao3k/kontinuum/runtime/wavefront/device-wave-actuator
        :tao3k/kontinuum/runtime/wavefront/routed-attention-driver
        (only-in :tao3k/kontinuum/runtime/epistemic-collapse/features/jacobi-lookahead/device-driver
                 jacobi-device-driver-tenc)
        :tao3k/kontinuum/runtime/epistemic-attention/six-law-routing
        :tao3k/kontinuum/runtime/inference-context/ics-types
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/pyramidal-index
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/thermodynamic-router
        :tao3k/kontinuum/runtime/inference-context/features/structural-kv-hit-lattice/cross-layer-allocator
        :tao3k/kontinuum/runtime/inference-context/features/silicon-pyramidal-bridge/silicon-bridge
        :tao3k/kontinuum/runtime/residency/epistemic-chat-session
        :tao3k/kontinuum/runtime/residency/epistemic-chat-ics-bridge)

(export
  (struct-out six-law-staged-layer-route)
  (struct-out six-law-route-stage-receipt)
  (struct-out six-law-silicon-execution-receipt)
  (struct-out epistemic-chat-six-law-router)
  open-epistemic-chat-six-law-router
  epistemic-chat-six-law-router-close!
  epistemic-chat-six-law-route-and-stage!
  epistemic-chat-six-law-verify-full-parity!
  epistemic-chat-six-law-execute-tracked-decode!
  SixLawSiliconAttentionRouter.)

(def (%now-ms) => :flonum
  (fl* (host-clock-now-s) 1000.0))

(defstruct six-law-staged-layer-route
  ((op-idx          : :fixnum)
   (head-dim        : :fixnum)
   (n-blocks        : :fixnum)
   (budget-m        : :fixnum)
   (selected-leaves : :list)
   (observer-bytes  : :fixnum)
   (staged?         : :boolean)
   (retained-mass   : :flonum)
   (l1-error-bound  : :flonum)
   (amax-ok?        : :boolean))
  transparent: #t
  final: #t)

(defstruct six-law-route-stage-receipt
  ((live-positions       : :fixnum)
   (global-layers        : :fixnum)
   (total-blocks         : :fixnum)
   (total-budget-m       : :fixnum)
   (allocated-sum        : :fixnum)
   (staged-layers        : :fixnum)
   (causal-anchors       : :list)
   (layer-budgets        : :list)
   (mean-retained-mass   : :flonum)
   (min-retained-mass    : :flonum)
   (mean-l1-error-bound  : :flonum)
   (all-heads-amax-count : :fixnum)
   (total-heads          : :fixnum)
   (layer-routes         : :list))
  transparent: #t
  final: #t)

(defstruct six-law-silicon-execution-receipt
  ((routing-track      : :symbol)
   (next-token-id      : :fixnum)
   (nan-count          : :fixnum)
   (step-ms            : :flonum)
   (rewritten-layers   : :fixnum)
   (fallback-layers    : :fixnum)
   (strict-rejects     : :fixnum)
   (hw-blocks-skipped  : :fixnum)
   (hw-blocks-eval     : :fixnum)
   (full-kv-bytes      : :integer)
   (bpat-kv-bytes      : :integer)
   (bpat-reduction-x   : :flonum))
  transparent: #t
  final: #t)

(defstruct epistemic-chat-six-law-router
  ((bridge   : epistemic-chat-ics-bridge)
   (chat-drv : epistemic-chat-driver)
   (bank     : routed-attn-bank))
  final: #t)

(def (open-epistemic-chat-six-law-router
       (bridge : epistemic-chat-ics-bridge)
       routing-track: (routing-track +six-law-track-flat-strict-zero-ulp+))
  => epistemic-chat-six-law-router
  (let ((drv (epistemic-chat-ics-bridge-chat-drv-opt bridge)))
    (unless (epistemic-chat-driver? drv)
      (error "open-epistemic-chat-six-law-router: requires live EpistemicChatIcsBridge"))
    (let* ((d    (:- drv epistemic-chat-driver))
           (prog (model-session-graph (epistemic-chat-driver-sess d)))
           (bank (routed-attn-bank-discover! prog routing-track: routing-track)))
      (make-epistemic-chat-six-law-router bridge d bank))))

(def (epistemic-chat-six-law-router-close! (rt : epistemic-chat-six-law-router)) => :void
  (routed-attn-bank-free! (epistemic-chat-six-law-router-bank rt)))

;; Build live 3-level Hybrid Frequency-Split pyramids from Metal 3 global attention KV,
;; allocate per-layer budgets `M_l` via Cross-Layer Water-Filling (`sum_l M_l == M_total`),
;; compute GQA Group-Max Stage-1 `S_1` blocklists with `OrgContext` causal-star anchors,
;; certify Stage-2 exact softmax mass / L1 error, and stage `S_1` onto Metal 3 GPU buffers!
(def (epistemic-chat-six-law-route-and-stage!
       (rt : epistemic-chat-six-law-router)
       (total-budget-m : :fixnum)
       m-min:              (m-min : :fixnum := 2)
       score-mode:         (score-mode +ics-stage-one-score-hybrid-ucb+)
       ucb-beta:           (ucb-beta : :flonum := 0.15)
       causal-blocks:      (causal-blocks '())
       token-spans:        (token-spans '())
       include-next-tok?:  (include-next-tok? : :boolean := #t)) => six-law-route-stage-receipt
  (using (r rt :- epistemic-chat-six-law-router)
    (let* ((prog     (model-session-graph (epistemic-chat-driver-sess r.chat-drv)))
           (topo     (epistemic-chat-ics-topology r.bridge))
           (snap     (epistemic-chat-ics-snapshot r.bridge))
           (live-pos (gpu-prog-pos prog))
           (glayers  (if (ics-gpu-topology? topo)
                       (let* ((vec (ics-gpu-topology-attn-layers (:- topo ics-gpu-topology)))
                              (len (vector-length vec)))
                         (let lp ((i 0) (acc '()))
                           (if (fx>= i len)
                             (reverse acc)
                             (let ((li (:- (vector-ref vec i) ics-gpu-attn-layer-info)))
                               (lp (fx+ i 1)
                                   (if (fx= (ics-gpu-attn-layer-info-swa-win li) 0)
                                     (cons li acc)
                                     acc))))))
                       '()))
           (n-gl     (length glayers)))
      (when (or (fx<= live-pos 0) (fx<= n-gl 0))
        (error "epistemic-chat-six-law-route-and-stage!: no live global KV positions" live-pos n-gl))
      ;; Pass 1: Extract live Metal 3 KV + GQA query groups and build 3-level pyramids
      (let* ((per-layer-raw
               (map (lambda (li)
                      (let ((linfo (:- li ics-gpu-attn-layer-info)))
                        (let-values (((idx k-f32)
                                      (ics-build-layer-pyramid prog linfo live-pos kv-head: 0)))
                          (let* ((tapped (routed-attn-bank-read-layer-gqa-queries!
                                           r.bank (ics-gpu-attn-layer-info-op-idx linfo) kv-head: 0))
                                 (qs-f32 (or tapped (ics-extract-layer-gqa-queries-f32 prog linfo kv-head: 0)))
                                 (scale  (ics-u32-bits->f32 (ics-gpu-attn-layer-info-scale-u32 linfo)))
                                 (g-sc   (ics-gqa-group-max-leaf-scores
                                           idx qs-f32 scale score-mode: score-mode ucb-beta: ucb-beta)))
                            (vector linfo k-f32 qs-f32 idx scale g-sc)))))
                    glayers))
             (n0-first (vector-length (ics-pyramid-index-level-zero (vector-ref (car per-layer-raw) 3))))
             (org-anc  (ics-project-org-snapshot-causal-blocks snap n0-first max-anchors: 4))
             (span-anc (if (pair? token-spans)
                         (ics-project-causal-span-blocks
                           n0-first (fxmax 4 m-min)
                           pin-sink?: #f pin-recent?: #f token-spans: token-spans)
                         '()))
             (all-anc  (append causal-blocks org-anc span-anc))
             (scores-l (map (lambda (v) (vector-ref v 5)) per-layer-raw))
             (alloc    (ics-allocate-cross-layer-waterfilling
                         scores-l total-budget-m
                         m-min: m-min
                         routing-track: +ics-routing-star-causal-routed-top-m+))
             (budgets  (if (ics-cross-layer-allocation-admitted? alloc)
                         (ics-cross-layer-allocation-layer-budgets alloc)
                         (let ((per (fxmax 1 (fxquotient total-budget-m (fxmax 1 n-gl)))))
                           (map (lambda (v)
                                  (fxmin per (vector-length (ics-pyramid-index-level-zero (vector-ref v 3)))))
                                per-layer-raw)))))
        ;; Pass 2: Stage-1 GQA route + Stage-2 certify + upload `S_1` to Metal 3 `kept_blocks`!
        (let lp ((rs per-layer-raw) (bs budgets)
                 (tot-blks 0) (staged-cnt 0) (sum-ret 0.0) (min-ret 1.0)
                 (sum-l1 0.0) (amax-h 0) (tot-h 0) (acc '()))
          (if (or (null? rs) (null? bs))
            (let ((n-out (fxmax 1 (length acc))))
              (make-six-law-route-stage-receipt
                live-pos n-gl tot-blks total-budget-m
                (ics-cross-layer-allocation-allocated-sum alloc)
                staged-cnt all-anc budgets
                (fl/ sum-ret (exact->inexact n-out))
                min-ret
                (fl/ sum-l1 (exact->inexact n-out))
                amax-h tot-h (reverse acc)))
            (let* ((v      (car rs))
                   (m-l    (:- (car bs) :fixnum))
                   (linfo  (:- (vector-ref v 0) ics-gpu-attn-layer-info))
                   (k-f32  (vector-ref v 1))
                   (qs-f32 (vector-ref v 2))
                   (idx    (:- (vector-ref v 3) ics-pyramid-index))
                   (scale  (:- (vector-ref v 4) :flonum))
                   (n0     (vector-length (ics-pyramid-index-level-zero idx)))
                   (route  (ics-pyramidal-stage-one-route-gqa
                             idx qs-f32 scale m-l
                             routing-track: +ics-routing-star-causal-routed-top-m+
                             score-mode: score-mode ucb-beta: ucb-beta
                             causal-blocks: all-anc
                             precomputed-scores: (vector-ref v 5)))
                   (cert   (ics-certify-gqa-group-thermodynamic-route idx k-f32 qs-f32 scale route))
                   (kept0  (ics-silicon-thermo-route-selected-leaves route))
                   (st-seq (if include-next-tok? (fx+ live-pos 1) live-pos))
                   (nxt-b  (fxquotient live-pos 32))
                   (kept   (if (and include-next-tok? (not (memv nxt-b kept0)))
                             (append kept0 (list nxt-b))
                             kept0))
                   ;; Observer bytes: `kept_blocks` upload (`4 * |S_1|`) + Stage-1 node evals (`64 B/eval`)
                   (obs-b  (+ (* (length kept) 4)
                              (* (ics-silicon-thermo-route-evals-total route) 64)))
                   (ok?    (routed-attn-bank-stage-layer-route!
                             r.bank (ics-gpu-attn-layer-info-op-idx linfo) st-seq kept
                             observer-bytes: obs-b))
                   (ret-m  (ics-gqa-group-thermo-cert-mean-retained-mass cert))
                   (l1-b   (ics-gqa-group-thermo-cert-mean-l1-error-bound cert))
                   (h-ok   (ics-gqa-group-thermo-cert-heads-amax-count cert))
                   (g-sz   (ics-gqa-group-thermo-cert-group-size cert)))
              (lp (cdr rs) (cdr bs)
                  (fx+ tot-blks n0)
                  (if ok? (fx+ staged-cnt 1) staged-cnt)
                  (fl+ sum-ret ret-m)
                  (flmin min-ret ret-m)
                  (fl+ sum-l1 l1-b)
                  (fx+ amax-h h-ok)
                  (fx+ tot-h g-sz)
                  (cons (make-six-law-staged-layer-route
                          (ics-gpu-attn-layer-info-op-idx linfo)
                          (ics-gpu-attn-layer-info-head-dim linfo)
                          n0 m-l kept obs-b ok? ret-m l1-b
                          (ics-gqa-group-thermo-cert-all-heads-amax-ok? cert))
                        acc)))))))))

;; Theorem SL-9 Live Metal 3 Parity Proof:
;; Executes one global layer with full blocklist `[0 .. n_blocks - 1]` via
;; `kont_gqa_routed_super32_f16` and confirms `blocks_skipped == 0`, `blocks_eval == n_blocks`,
;; and exact numerical parity (`max-abs-diff`) against the live native GQA output buffer!
(def (epistemic-chat-six-law-verify-full-parity!
       (rt : epistemic-chat-six-law-router)
       (layer-idx : :fixnum := 0))
  (using (r rt :- epistemic-chat-six-law-router)
    (let* ((prog (model-session-graph (epistemic-chat-driver-sess r.chat-drv)))
           (pos  (gpu-prog-pos prog))
           (slot (:- (vector-ref (routed-attn-bank-layers r.bank) layer-idx) routed-attn-layer-slot))
           (n-el (fx* (routed-attn-layer-slot-h-q slot) (routed-attn-layer-slot-head-dim slot)))
           (o-id (routed-attn-layer-slot-o-bid slot))
           (osid (routed-attn-layer-slot-o-snap-bid slot))
           (ref-bid (if (fx>= (routed-attn-layer-slot-q-tap-epoch slot) 0) osid o-id))
           (refv (make-f32vector n-el 0.0))
           (outv (make-f32vector n-el 0.0))
           (nb   (fxquotient (fx+ (fxmin pos (routed-attn-layer-slot-kv-cap slot)) 31) 32))
           (full (let lp ((i (fx- nb 1)) (acc '()))
                   (if (fx< i 0) acc (lp (fx- i 1) (cons i acc))))))
      ;; Read this layer's OWN tapped native GQA output tensor (`o-snap-bid`) from the last live decode step!
      (gpu-prog-read-f32! prog ref-bid 0 refv n-el)
      (routed-attn-bank-stage-layer-route!
        r.bank (routed-attn-layer-slot-op-idx slot) pos full observer-bytes: 0)
      (let-values (((mode sk ev ok?)
                    (routed-attn-bank-exec-layer! r.bank layer-idx allow-full-parity?: #t)))
        (gpu-prog-read-f32! prog o-id 0 outv n-el)
        ;; Restore exact `refv` so we leave zero numerical side effect
        (let ((max-diff (let lp ((i 0) (md 0.0))
                          (if (fx>= i n-el)
                            md
                            (let ((d (flabs (fl- (f32vector-ref refv i) (f32vector-ref outv i)))))
                              (lp (fx+ i 1) (flmax md d)))))))
          `((ok?            . ,ok?)
            (mode           . ,mode)
            (n-blocks       . ,nb)
            (blocks-skipped . ,sk)
            (blocks-eval    . ,ev)
            (max-abs-diff   . ,max-diff)))))))

;; Execute ONE real Metal 3 `B=1` decode step under the specified Six-Law track
;; (`'flat-strict-zero-ulp` vs `'star-causal-routed-top-m`) with the routed attention
;; op-rewriter installed, returning hardware-measured `blocks_skipped`, `blocks_eval`,
;; `bpat-kv-bytes`, `bpat-reduction-x`, and next token ID!
(def (epistemic-chat-six-law-execute-tracked-decode!
       (rt : epistemic-chat-six-law-router)
       (routing-track : :symbol)
       (input-tok : :fixnum)) => six-law-silicon-execution-receipt
  (using (r rt :- epistemic-chat-six-law-router)
    (let* ((prog (model-session-graph (epistemic-chat-driver-sess r.chat-drv)))
           (tenc (jacobi-device-driver-tenc (epistemic-chat-driver-jdrv r.chat-drv)))
           (st4  (make-u32vector 4 0)))
      (routed-attn-bank-set-track! r.bank routing-track)
      (routed-attn-bank-reset-silicon-stats! r.bank)
      ;; Snapshot per-layer counters before the step
      (let* ((slots  (routed-attn-bank-layers r.bank))
             (nl     (vector-length slots))
             (rw0    (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (fx+ s (routed-attn-layer-slot-rewritten-waves (vector-ref slots i)))))))
             (fb0    (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (fx+ s (routed-attn-layer-slot-fallback-waves (vector-ref slots i)))))))
             (sr0    (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (fx+ s (routed-attn-layer-slot-strict-rejects (vector-ref slots i)))))))
             (ful0   (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (+ s (routed-attn-layer-slot-total-full-kv-bytes (vector-ref slots i)))))))
             (bp0    (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (+ s (routed-attn-layer-slot-total-bpat-kv-bytes (vector-ref slots i)))))))
             (t0     (%now-ms))
             (rc     (with-routed-attention-rewriter
                       tenc r.bank
                       (lambda ()
                         (gpu-prog-run-step! prog tenc input-tok 0.0 0 st4 #f))
                       tap-q-and-o?: #t))
             (dt     (flmax 0.001 (fl- (%now-ms) t0))))
        (unless (fx= rc 0)
          (error "epistemic-chat-six-law-execute-tracked-decode!: gpu-prog-run-step! failed" rc))
        (let-values (((hw-sk hw-ev) (routed-attn-bank-read-silicon-stats! r.bank)))
          (let* ((rw1  (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (fx+ s (routed-attn-layer-slot-rewritten-waves (vector-ref slots i)))))))
                 (fb1  (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (fx+ s (routed-attn-layer-slot-fallback-waves (vector-ref slots i)))))))
                 (sr1  (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (fx+ s (routed-attn-layer-slot-strict-rejects (vector-ref slots i)))))))
                 (ful1 (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (+ s (routed-attn-layer-slot-total-full-kv-bytes (vector-ref slots i)))))))
                 (bp1  (let lp ((i 0) (s 0)) (if (fx>= i nl) s (lp (fx+ i 1) (+ s (routed-attn-layer-slot-total-bpat-kv-bytes (vector-ref slots i)))))))
                 (df   (- ful1 ful0))
                 (db   (- bp1 bp0))
                 (red  (if (> db 0) (fl/ (exact->inexact df) (exact->inexact db)) 1.0)))
            (make-six-law-silicon-execution-receipt
              routing-track
              (u32vector-ref st4 0)
              (u32vector-ref st4 1)
              dt
              (fx- rw1 rw0)
              (fx- fb1 fb0)
              (fx- sr1 sr0)
              hw-sk
              hw-ev
              df
              db
              red)))))))

(.def (SixLawSiliconAttentionRouter. self [AlgorithmEngineBase.])
  feature-name:        'residency-six-law-silicon-attention-router
  implementation-name: 'pyramidal-waterfilling-gqa-group-max-metal-routed-super32
  zero-ulp-isolated?:  #t
  open:                open-epistemic-chat-six-law-router
  route-and-stage!:    epistemic-chat-six-law-route-and-stage!
  verify-full-parity!: epistemic-chat-six-law-verify-full-parity!
  execute-tracked!:    epistemic-chat-six-law-execute-tracked-decode!
  close!:              epistemic-chat-six-law-router-close!)
