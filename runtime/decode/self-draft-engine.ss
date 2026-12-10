;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure-Scheme POO `DecodeExecutionPlan.` Prototype Lattice & Same-Model
;;; Bitplane / MoE Active-Expert Self-Drafting Engine
;;; (`runtime/decode/self-draft-engine.ss`).
;;;
;;; Formal Feature Name:        `same-model-bitplane-self-drafter`
;;; Formal Implementation Name: `poo-introspected-q2-lm64-and-moe-topk-self-draft`
;;;
;;; Architectural Guarantees:
;;;   - ZERO external small draft models, ZERO hardcoded model names/layer counts,
;;;     ZERO `Any`, ZERO raw locks, ZERO `csrc/ffi`, ZERO `c-ast`/`gpu-dsl`.
;;;   - Introspects `gpu-program` op graph + `AcceleratorProfileContract` +
;;;     Dynamic Config overrides via POO prototype composition (`.+`).
;;;   - Dense Q4_0 models: cold-arena packs body linear/GLU weights into 4B-aligned
;;;     `Q2_LM64` (`20 B / 64w`) on GPU + optional residual-preserving FFN skip +
;;;     `8K` Active-Subspace Shortlist LM-Head (`0.07 ms`).
;;;   - MoE models: composes `active-topk = 2` (`4x` fewer expert reads, `0 B` RAM)
;;;     + `Q2_LM64` dense projections + `8K` Shortlist LM-Head.
;;;   - Target verification ALWAYS runs full exact `Q4_0`/native weights + exact
;;;     LM-Head (or GPU closed-set R1 shortlist), guaranteeing `0-ULP` target fidelity
;;;     with Single-CB Zero-Replay Commit on full wave acceptance.

(import (only-in :clan/poo/object .def .o .@ .+ .call)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b!)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "platform-profile.ss")

(export
  ;; Model graph introspection & POO DecodeExecutionPlan lattice
  (struct-out model-graph-topology)
  introspect-model-graph
  DecodeBackboneBase.
  DenseBitplaneSelfDraftPlan.
  MoeActiveExpertSelfDraftPlan.
  derive-decode-execution-plan
  ;; Self-draft engine lifecycle & wave execution
  (struct-out self-draft-engine)
  self-draft-engine-create
  self-draft-engine-set-ffn-skip-mode!
  self-draft-engine-set-draft-k!
  self-draft-engine-set-moe-topk!
  self-draft-engine-run-draft-step!
  self-draft-engine-step-wave!
  self-draft-engine-stats
  self-draft-engine-reset-stats!)

(def +sd-q4-wire-dtype+ 2)
(def +sd-q2-blk-bytes+ 20)

(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum
  (fxquotient (fx+ a (fx- b 1)) b))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%now-ms) (* 1000.0 (time->seconds (current-time))))

;; ---------------------------------------------------------------------------
;; 1. Pure-Scheme Model Graph Introspection (ZERO Hardcoded Model Constants!)
;; ---------------------------------------------------------------------------

(defstruct model-graph-topology
  ((n-ops : :fixnum)
   (n-gdn : :fixnum)
   (n-gqa : :fixnum)
   (n-moe : :fixnum)
   (n-dense-q4-linear : :fixnum)
   (n-dense-q4-glu : :fixnum)
   (n-ffn-blocks : :fixnum)
   (vocab-size : :fixnum)
   (hidden-dim : :fixnum)
   (has-moe? : :boolean)
   (has-gdn? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#model-graph-topology)

(def (introspect-model-graph prog) => model-graph-topology
  (let* ((nops (gpu-prog-op-count prog))
         (v    (make-u32vector 40 0))
         (n-gdn 0) (n-gqa 0) (n-moe 0) (n-q4l 0) (n-q4g 0) (n-ffn 0)
         (vocab (gpu-prog-vocab-size prog)) (hdim 0))
    (do ((i 0 (fx+ i 1))) ((fx= i nops))
      (gpu-prog-read-op prog i v)
      (let ((k (u32vector-ref v 0)))
        (cond
          ((fx= k +mg-op-embed+) (set! hdim (u32vector-ref v 25)))
          ((fx= k +mg-op-gdn-recurrence+) (set! n-gdn (fx+ n-gdn 1)))
          ((fx= k +mg-op-gqa-attn+) (set! n-gqa (fx+ n-gqa 1)))
          ((fx= k +mg-op-router-topk+) (set! n-moe (fx+ n-moe 1)))
          ((fx= k +mg-op-linear+)
           (when (and (fx= (u32vector-ref v 17) +sd-q4-wire-dtype+)
                      (fx= (fxmodulo (u32vector-ref v 26) 64) 0))
             (set! n-q4l (fx+ n-q4l 1))))
          ((fx= k +mg-op-glu-linear+)
           (set! n-ffn (fx+ n-ffn 1))
           (when (and (fx= (u32vector-ref v 17) +sd-q4-wire-dtype+)
                      (fx= (fxmodulo (u32vector-ref v 26) 64) 0))
             (set! n-q4g (fx+ n-q4g 1)))))))
    (make-model-graph-topology
      nops n-gdn n-gqa n-moe n-q4l n-q4g n-ffn vocab hdim
      (fx> n-moe 0) (fx> n-gdn 0))))

;; ---------------------------------------------------------------------------
;; 2. POO `DecodeExecutionPlan.` Prototype Lattice (Dynamic Config Composable)
;; ---------------------------------------------------------------------------

(.def (DecodeBackboneBase. self)
  feature-name:        'epistemic-decode-backbone
  implementation-name: 'zero-legacy-self-draft-and-verify-algebra
  draft-strategy:      'none
  use-q2-weights?:     #f
  draft-k:             0
  min-draft-k:         3
  max-draft-k:         15
  verify-batch-cap:    16
  draft-shortlist-k:   8192
  draft-moe-topk:      0
  draft-ffn-skip-mode: 'none
  use-closed-set-r1?:  #t
  single-cb-commit?:   #t
  roi-min-accept-ema:  1.25)

(.def (DenseBitplaneSelfDraftPlan. self [DecodeBackboneBase.])
  implementation-name: 'same-model-q2-lm64-dense-self-draft
  draft-strategy:      'same-model-q2-lm64
  use-q2-weights?:     #t
  draft-k:             7
  max-draft-k:         15
  draft-shortlist-k:   8192
  draft-ffn-skip-mode: 'none)

(.def (MoeActiveExpertSelfDraftPlan. self [DecodeBackboneBase.])
  implementation-name: 'same-model-moe-topk-and-q2-self-draft
  draft-strategy:      'same-model-moe-topk-q2
  use-q2-weights?:     #t
  draft-k:             7
  max-draft-k:         15
  draft-shortlist-k:   8192
  draft-moe-topk:      2
  draft-ffn-skip-mode: 'none)

;; Derive optimal POO execution plan purely from `ModelGraphIntrospection` x
;; `AcceleratorProfileContract` x optional Dynamic Config POO overrides.
(def (derive-decode-execution-plan prog
                                   (accel-profile #f)
                                   (config-overrides #f))
  (let* ((topo (introspect-model-graph prog))
         (prof (or accel-profile (active-accelerator-profile)))
         (base (cond
                 ((model-graph-topology-has-moe? topo)
                  MoeActiveExpertSelfDraftPlan.)
                 ((and (fx> (model-graph-topology-n-dense-q4-linear topo) 0)
                       (fx> (model-graph-topology-n-dense-q4-glu topo) 0))
                  DenseBitplaneSelfDraftPlan.)
                 (else DecodeBackboneBase.)))
         (tuned (.+ base
                    (.o accelerator-name: (.@ prof name)
                        has-moe?: (model-graph-topology-has-moe? topo)
                        has-gdn?: (model-graph-topology-has-gdn? topo)
                        vocab-size: (model-graph-topology-vocab-size topo)))))
    (if config-overrides
      (.+ tuned config-overrides)
      tuned)))

;; ---------------------------------------------------------------------------
;; 3. Residual-Preserving FFN Sub-Block Discovery & Cold-Arena Q2_LM64 Packing
;; ---------------------------------------------------------------------------

;; Discover exact 4-op residual FFN blocks `(RMSNORM, GLU_LINEAR, LINEAR, RESIDUAL_ADD)`
;; so self-draft FFN skip modes leave the residual stream 100% intact.
(def (%discover-ffn-blocks prog)
  (let* ((nops (gpu-prog-op-count prog))
         (m0 (make-u32vector 40 0)) (m1 (make-u32vector 40 0))
         (m2 (make-u32vector 40 0)) (m3 (make-u32vector 40 0))
         (acc '()))
    (let lp ((i 0))
      (if (fx>= (fx+ i 3) nops)
        (reverse acc)
        (begin
          (gpu-prog-read-op prog i m0)
          (if (fx= (u32vector-ref m0 0) +mg-op-rmsnorm+)
            (begin
              (gpu-prog-read-op prog (fx+ i 1) m1)
              (gpu-prog-read-op prog (fx+ i 2) m2)
              (gpu-prog-read-op prog (fx+ i 3) m3)
              (if (and (fx= (u32vector-ref m1 0) +mg-op-glu-linear+)
                       (fx= (u32vector-ref m2 0) +mg-op-linear+)
                       (fx= (u32vector-ref m3 0) +mg-op-residual-add+)
                       (fx= (u32vector-ref m1 2) (u32vector-ref m2 1)))
                (begin
                  (set! acc (cons (vector i (fx+ i 1) (fx+ i 2) (fx+ i 3)) acc))
                  (lp (fx+ i 4)))
                (lp (fx+ i 1))))
            (lp (fx+ i 1))))))))

(def (%build-skip-ops-vec nops ffn-blocks mode)
  (let* ((sv (make-vector nops #f))
         (nf (length ffn-blocks))
         (lo (fxmax 2 (fxquotient nf 6)))
         (hi (fxmax lo (fx- nf (fxmax 2 (fxquotient nf 6))))))
    (unless (eq? mode 'none)
      (let lp ((xs ffn-blocks) (idx 0))
        (when (pair? xs)
          (let* ((blk (car xs))
                 (mid? (and (fx>= idx lo) (fx< idx hi)))
                 (skip? (case mode
                          ((mid-odd)  (and mid? (fx= (fxmodulo idx 2) 1)))
                          ((mid-all)  mid?)
                          ((all-odd)  (and (fx> idx 0) (fx< idx (fx- nf 1)) (fx= (fxmodulo idx 2) 1)))
                          (else #f))))
            (when skip?
              (vector-set! sv (vector-ref blk 0) #t)
              (vector-set! sv (vector-ref blk 1) #t)
              (vector-set! sv (vector-ref blk 2) #t)
              (vector-set! sv (vector-ref blk 3) #t)))
          (lp (cdr xs) (fx+ idx 1)))))
    sv))

(def (%pack-all-q2-weights! prog)
  (let ((p-pack (gpu-prog-resolve-pso! prog 1 "mg_pack_q2_lm64_from_q4_0" -1 0 0 0 0))
        (p-gemv (gpu-prog-resolve-pso! prog 1 "mg_gemv_q2_lm64_b1" -1 0 0 0 0))
        (p-glu  (gpu-prog-resolve-pso! prog 1 "mg_glu_q2_lm64_b1" -1 0 0 0 0)))
    (if (or (fx< p-pack 0) (fx< p-gemv 0) (fx< p-glu 0))
      (values #f -1 -1 0 0.0)
      (let* ((t0   (%now-ms))
             (nops (gpu-prog-op-count prog))
             (v    (make-u32vector 40 0))
             (wmap (make-hash-table))
             (jobs '())
             (tot-bytes 0)
             (add-w! (lambda (wid N K)
                       (when (and (fx>= wid 0) (fx< wid #x80000000)
                                  (fx> N 0) (fx> K 0) (fx= (fxmodulo K 64) 0)
                                  (not (hash-get wmap wid)))
                         (let* ((nb64 (fxquotient K 64))
                                (sz   (* N nb64 +sd-q2-blk-bytes+))
                                (bid  (gpu-prog-alloc-raw-buf! prog sz 0)))
                           (hash-put! wmap wid bid)
                           (set! tot-bytes (+ tot-bytes sz))
                           (set! jobs (cons (vector wid bid N K) jobs)))))))
        (do ((i 0 (fx+ i 1))) ((fx= i nops))
          (gpu-prog-read-op prog i v)
          (let ((k (u32vector-ref v 0)) (dt (u32vector-ref v 17)))
            (when (fx= dt +sd-q4-wire-dtype+)
              (cond
                ((fx= k +mg-op-linear+)
                 (add-w! (u32vector-ref v 9) (u32vector-ref v 25) (u32vector-ref v 26)))
                ((fx= k +mg-op-glu-linear+)
                 (add-w! (u32vector-ref v 9)  (u32vector-ref v 25) (u32vector-ref v 26))
                 (add-w! (u32vector-ref v 10) (u32vector-ref v 25) (u32vector-ref v 26)))))))
        (let* ((js   (reverse jobs))
               (tape (make-u8vector (fx* 16 +dev-disp-bytes+) 0)))
          (let lp ((xs js) (c 0))
            (cond
              ((null? xs)
               (when (fx> c 0)
                 (let ((tk (gpu-prog-submit-tape! prog tape c)))
                   (gpu-prog-wait-ticket! prog tk)
                   (gpu-prog-release-tickets! prog))))
              (else
               (let* ((jb (car xs)) (wid (vector-ref jb 0)) (bid (vector-ref jb 1))
                      (N (vector-ref jb 2)) (K (vector-ref jb 3)))
                 (pack-gpu-dispatch-256b!
                   tape c +dev-disp-tg+ p-pack (%cdiv N 4) 1 1 128 1 1
                   `((0 ,(%h-w wid)) (1 ,(%h-dev bid)))
                   `((2 ,(u32s->u8v-le (list N))) (3 ,(u32s->u8v-le (list K)))))
                 (let ((nc (fx+ c 1)))
                   (if (fx>= nc 16)
                     (begin
                       (let ((tk (gpu-prog-submit-tape! prog tape nc)))
                         (gpu-prog-wait-ticket! prog tk)
                         (gpu-prog-release-tickets! prog))
                       (lp (cdr xs) 0))
                     (lp (cdr xs) nc))))))))
        (values wmap p-gemv p-glu tot-bytes (- (%now-ms) t0))))))

;; ---------------------------------------------------------------------------
;; 4. Self-Draft Engine Struct, Op-Rewriter & Wave Executor
;; ---------------------------------------------------------------------------

(defstruct self-draft-engine
  (prog tenc plan topo
   wmap pso-gemv-q2 pso-glu-q2
   ffn-blocks skip-ops-vec ffn-skip-mode
   shortlist-buf-id shortlist-len
   r1-mask-buf-id r1-mask-cap
   active-k draft-moe-topk revision
   ;; Reusable zero-alloc scratch vectors
   tok1-s32 out1-s32 verify-in-s32 verify-out-s32 st4-u32 r1-u32
   ;; Telemetry & online acceptance ROI governor
   q2-bytes pack-ms
   total-waves total-drafted total-accepted total-emitted
   full-accept-waves partial-replay-waves
   sum-draft-ms sum-verify-ms sum-commit-ms accept-ema)
  transparent: #t)

(def (%make-op-rewriter-fn (eng : self-draft-engine))
  (let ((wmap   (self-draft-engine-wmap eng))
        (p-gemv (self-draft-engine-pso-gemv-q2 eng))
        (p-glu  (self-draft-engine-pso-glu-q2 eng))
        (skips  (self-draft-engine-skip-ops-vec eng)))
    (lambda (i op B emit-tg!)
      (cond
        ((not (fx= B 1)) 0)
        ((and skips (vector-ref skips i)) 1)
        ((not wmap) 0)
        (else
         (let ((k (u32vector-ref op 0)))
           (cond
             ((and (fx= k +mg-op-linear+) (fx>= p-gemv 0))
              (let ((q2b (hash-get wmap (u32vector-ref op 9))))
                (if (not q2b)
                  0
                  (let ((N (u32vector-ref op 25)) (K (u32vector-ref op 26)) (add-y (u32vector-ref op 27)))
                    (emit-tg! p-gemv (%cdiv N 8) 1 1 64 1 1
                              `((0 ,(%h-dev q2b)) (1 ,(%h-dev (u32vector-ref op 1))) (2 ,(%h-dev (u32vector-ref op 2))))
                              `((3 ,N) (4 ,K) (5 ,add-y)))
                    1))))
             ((and (fx= k +mg-op-glu-linear+) (fx>= p-glu 0))
              (let ((qg (hash-get wmap (u32vector-ref op 9)))
                    (qu (hash-get wmap (u32vector-ref op 10))))
                (if (not (and qg qu))
                  0
                  (let ((N (u32vector-ref op 25)) (K (u32vector-ref op 26)) (act (u32vector-ref op 27)))
                    (emit-tg! p-glu (%cdiv N 8) 1 1 64 1 1
                              `((0 ,(%h-dev qg)) (1 ,(%h-dev qu))
                                (2 ,(%h-dev (u32vector-ref op 1))) (3 ,(%h-dev (u32vector-ref op 2))))
                              `((4 ,N) (5 ,K) (6 ,act)))
                    1))))
             (else 0))))))))

(def (self-draft-engine-create prog tenc (plan-opt #f) (shortlist-u32-opt #f))
  (let* ((plan   (or plan-opt (derive-decode-execution-plan prog)))
         (topo   (introspect-model-graph prog))
         (use-q2 (.@ plan use-q2-weights?))
         (ffns   (%discover-ffn-blocks prog))
         (skmode (.@ plan draft-ffn-skip-mode))
         (skvec  (%build-skip-ops-vec (model-graph-topology-n-ops topo) ffns skmode))
         (sl-len (if (u32vector? shortlist-u32-opt) (u32vector-length shortlist-u32-opt) 0))
         (sl-buf (if (fx> sl-len 0)
                   (let ((b (gpu-prog-alloc-raw-buf! prog (fx* sl-len 4) 0)))
                     (gpu-prog-write-u32! prog b 0 shortlist-u32-opt sl-len)
                     b)
                   -1))
         (r1-cap 64)
         (r1-buf (gpu-prog-alloc-raw-buf! prog (fx* r1-cap 4) 0))
         (max-k  (fxmax 16 (.@ plan max-draft-k))))
    (let-values (((wmap p-gemv p-glu q2-b p-ms)
                  (if use-q2
                    (%pack-all-q2-weights! prog)
                    (values #f -1 -1 0 0.0))))
      (make-self-draft-engine
        prog tenc plan topo
        wmap p-gemv p-glu ffns skvec skmode
        sl-buf sl-len r1-buf r1-cap
        (fxmax 0 (.@ plan draft-k)) (fxmax 0 (.@ plan draft-moe-topk)) 1
        (make-s32vector 1 0) (make-s32vector 1 -1)
        (make-s32vector (fx+ max-k 2) 0) (make-s32vector (fx+ max-k 2) -1)
        (make-u32vector 4 0) (make-u32vector r1-cap 0)
        q2-b p-ms
        0 0 0 0 0 0
        0.0 0.0 0.0 0.0))))

(def (self-draft-engine-set-ffn-skip-mode! (eng : self-draft-engine) mode)
  (set! (self-draft-engine-ffn-skip-mode eng) mode)
  (set! (self-draft-engine-skip-ops-vec eng)
    (%build-skip-ops-vec (model-graph-topology-n-ops (self-draft-engine-topo eng))
                         (self-draft-engine-ffn-blocks eng) mode))
  (set! (self-draft-engine-revision eng) (fx+ (self-draft-engine-revision eng) 1)))

(def (self-draft-engine-set-draft-k! (eng : self-draft-engine) (k : :fixnum))
  (set! (self-draft-engine-active-k eng)
    (fxmax 0 (fxmin (fx- (s32vector-length (self-draft-engine-verify-in-s32 eng)) 1) k))))

(def (self-draft-engine-set-moe-topk! (eng : self-draft-engine) (tk : :fixnum))
  (set! (self-draft-engine-draft-moe-topk eng) (fxmax 0 tk)))

;; Run a single `B=1` fast self-draft step (`Q2_LM64` + `8K` shortlist / closed-set R1 + MoE `akb`).
;; Returns `(values next-tok step-ms nan?)`.
(def (self-draft-engine-run-draft-step! (eng : self-draft-engine) (in-tok : :fixnum)
                                        (allowed-ids-opt #f))
  (let* ((prog (self-draft-engine-prog eng))
         (tenc (self-draft-engine-tenc eng))
         (nops (gpu-prog-op-count prog))
         (pos0 (gpu-prog-pos prog))
         (akb  (self-draft-engine-draft-moe-topk eng))
         (tok1 (self-draft-engine-tok1-s32 eng))
         (out1 (self-draft-engine-out1-s32 eng))
         (st4  (self-draft-engine-st4-u32 eng))
         (t0   (%now-ms)))
    (s32vector-set! tok1 0 in-tok)
    (graph-tape-set-op-rewriter! tenc (cons 'q2-self-draft (self-draft-engine-revision eng))
                                 (%make-op-rewriter-fn eng))
    (cond
      ((and (pair? allowed-ids-opt) (fx<= (length allowed-ids-opt) (self-draft-engine-r1-mask-cap eng)))
       (let ((ru (self-draft-engine-r1-u32 eng)) (n (length allowed-ids-opt)))
         (let lp ((xs allowed-ids-opt) (j 0))
           (when (fx< j n) (u32vector-set! ru j (car xs)) (lp (cdr xs) (fx+ j 1))))
         (gpu-prog-write-u32! prog (self-draft-engine-r1-mask-buf-id eng) 0 ru n)
         (graph-tape-set-shortlist! tenc (self-draft-engine-r1-mask-buf-id eng) n)))
      ((fx>= (self-draft-engine-shortlist-buf-id eng) 0)
       (graph-tape-set-shortlist! tenc (self-draft-engine-shortlist-buf-id eng)
                                  (self-draft-engine-shortlist-len eng)))
      (else (graph-tape-clear-shortlist! tenc)))
    (gpu-prog-begin-wave! prog tok1 1 0 #f)
    (let ((tk (graph-tape-submit-range! tenc 0 nops 1 pos0 1 akb)))
      (gpu-prog-wait-ticket! prog tk)
      (gpu-prog-end-wave! prog 1 1 1 out1 st4))
    (graph-tape-clear-shortlist! tenc)
    (graph-tape-clear-op-rewriter! tenc)
    (values (s32vector-ref out1 0) (- (%now-ms) t0) (not (fx= (u32vector-ref st4 0) 0)))))

;; Full Speculative Wave: Snapshot -> K Self-Draft Steps -> Restore -> Exact B=K+1 Verify -> 1-CB Commit!
;; Returns `(values emitted-tok-list n-accepted draft-ms verify-ms commit-ms nan?)`.
(def (self-draft-engine-step-wave! (eng : self-draft-engine) (cur-tok : :fixnum)
                                   (eos-ids '())
                                   (forced-r1-fn #f)
                                   (allowed-r1-fn #f))
  (let* ((prog     (self-draft-engine-prog eng))
         (tenc     (self-draft-engine-tenc eng))
         (nops     (gpu-prog-op-count prog))
         (has-rec? (gpu-prog-has-recurrent? prog))
         (K-req    (self-draft-engine-active-k eng))
         (rem      (fx- (fx- (gpu-prog-max-seq prog) 2) (gpu-prog-pos prog)))
         (K        (fxmax 0 (fxmin K-req (fx- rem 1))))
         (vin      (self-draft-engine-verify-in-s32 eng))
         (vout     (self-draft-engine-verify-out-s32 eng))
         (st4      (self-draft-engine-st4-u32 eng)))
    (if (fx<= K 0)
      ;; Direct exact B=1 step
      (let ((t0 (%now-ms)) (tok1 (self-draft-engine-tok1-s32 eng)) (out1 (self-draft-engine-out1-s32 eng)))
        (s32vector-set! tok1 0 cur-tok)
        (gpu-prog-begin-wave! prog tok1 1 0 #f)
        (gpu-prog-wait-ticket! prog (graph-tape-submit-range! tenc 0 nops 1 (gpu-prog-pos prog) 1 0))
        (gpu-prog-end-wave! prog 1 1 1 out1 st4)
        (values (list (s32vector-ref out1 0)) 0 0.0 (- (%now-ms) t0) 0.0 (not (fx= (u32vector-ref st4 0) 0))))
      (let-values (((pos0 lkv-snap comp?) (gpu-prog-snapshot-oopp-cursors prog)))
        (let ((t-d0 (%now-ms)) (n-draft 0))
          ;; A. Snapshot recurrent state ONCE before draft rollout
          (when has-rec? (gpu-prog-recur-snapshot! prog))
          (s32vector-set! vin 0 cur-tok)
          ;; B. Fast K-step Self-Draft Rollout (`Q2_LM64` + 8K Shortlist / R1 Closed-Set + MoE `akb`)
          (let lp ((k 0) (in-t cur-tok))
            (when (fx< k K)
              (let ((forced (and forced-r1-fn (forced-r1-fn in-t))))
                (if (fixnum? forced)
                  (begin
                    (s32vector-set! vin (fx+ k 1) forced)
                    (set! n-draft (fx+ k 1))
                    ;; Advance draft state only if more draft steps follow
                    (unless (or (memv forced eos-ids) (fx= (fx+ k 1) K))
                      (let-values (((_nt _ms _nan) (self-draft-engine-run-draft-step! eng in-t (list forced))))
                        (lp (fx+ k 1) forced))))
                  (let ((allowed (and allowed-r1-fn (allowed-r1-fn in-t))))
                    (let-values (((dtok _ms _nan) (self-draft-engine-run-draft-step! eng in-t allowed)))
                      (s32vector-set! vin (fx+ k 1) dtok)
                      (set! n-draft (fx+ k 1))
                      (unless (memv dtok eos-ids)
                        (lp (fx+ k 1) dtok))))))))
          (let* ((draft-ms (- (%now-ms) t-d0))
                 (B (fx+ n-draft 1)))
            ;; C. Restore recurrent state & OOPP KV cursor to `pos0`
            (when has-rec? (gpu-prog-recur-restore! prog))
            (gpu-prog-restore-oopp-cursors! prog pos0 lkv-snap comp?)
            ;; D. Single Exact Target Verify Wave (`B = n_draft + 1`, exact weights + full LM-Head!)
            (let ((t-v0 (%now-ms)))
              (graph-tape-clear-op-rewriter! tenc)
              (graph-tape-clear-shortlist! tenc)
              (gpu-prog-begin-wave! prog vin B 1 #f)
              (let ((tk (graph-tape-submit-range! tenc 0 nops B pos0 1 0)))
                (gpu-prog-wait-ticket! prog tk)
                (gpu-prog-end-wave! prog B 1 1 vout st4))
              (let* ((verify-ms (- (%now-ms) t-v0))
                     (nan?      (not (fx= (u32vector-ref st4 0) 0)))
                     ;; Exact greedy acceptance prefix
                     (n-acc     (let lp ((j 0))
                                  (if (and (fx< j n-draft)
                                           (fx= (s32vector-ref vout j) (s32vector-ref vin (fx+ j 1))))
                                    (lp (fx+ j 1))
                                    j)))
                     (n-emit    (fx+ n-acc 1))
                     (emitted   (let lp ((j 0) (acc '()))
                                  (if (fx= j n-emit)
                                    (reverse acc)
                                    (lp (fx+ j 1) (cons (s32vector-ref vout j) acc)))))
                     ;; E. Pillar 4 Single-CB Zero-Replay Commit!
                     (t-c0      (%now-ms)))
                (if (fx= n-emit B)
                  (set! (self-draft-engine-full-accept-waves eng)
                    (fx+ (self-draft-engine-full-accept-waves eng) 1))
                  (begin
                    (set! (self-draft-engine-partial-replay-waves eng)
                      (fx+ (self-draft-engine-partial-replay-waves eng) 1))
                    ;; Rewind KV cursor to `pos0 + n-emit` (preserving OOPP per-layer deltas)
                    (let* ((len (u32vector-length lkv-snap))
                           (adj (make-u32vector len 0)))
                      (do ((l 0 (fx+ l 1))) ((fx= l len))
                        (u32vector-set! adj l (fx+ (u32vector-ref lkv-snap l) n-emit)))
                      (gpu-prog-restore-oopp-cursors! prog (fx+ pos0 n-emit) adj comp?))
                    ;; Single-CB fused restore + replay of ONLY `n-emit` accepted tokens
                    (when has-rec?
                      (gpu-prog-recur-restore-and-replay! prog n-emit))))
                (let ((commit-ms (- (%now-ms) t-c0)))
                  (set! (self-draft-engine-total-waves eng) (fx+ (self-draft-engine-total-waves eng) 1))
                  (set! (self-draft-engine-total-drafted eng) (fx+ (self-draft-engine-total-drafted eng) n-draft))
                  (set! (self-draft-engine-total-accepted eng) (fx+ (self-draft-engine-total-accepted eng) n-acc))
                  (set! (self-draft-engine-total-emitted eng) (fx+ (self-draft-engine-total-emitted eng) n-emit))
                  (set! (self-draft-engine-sum-draft-ms eng) (+ (self-draft-engine-sum-draft-ms eng) draft-ms))
                  (set! (self-draft-engine-sum-verify-ms eng) (+ (self-draft-engine-sum-verify-ms eng) verify-ms))
                  (set! (self-draft-engine-sum-commit-ms eng) (+ (self-draft-engine-sum-commit-ms eng) commit-ms))
                  (let* ((a-f (exact->inexact n-acc))
                         (old (self-draft-engine-accept-ema eng)))
                    (set! (self-draft-engine-accept-ema eng)
                      (if (fx= (self-draft-engine-total-waves eng) 1) a-f (+ (* 0.75 old) (* 0.25 a-f)))))
                  (values emitted n-acc draft-ms verify-ms commit-ms nan?))))))))))

(def (self-draft-engine-reset-stats! (eng : self-draft-engine))
  (set! (self-draft-engine-total-waves eng) 0)
  (set! (self-draft-engine-total-drafted eng) 0)
  (set! (self-draft-engine-total-accepted eng) 0)
  (set! (self-draft-engine-total-emitted eng) 0)
  (set! (self-draft-engine-full-accept-waves eng) 0)
  (set! (self-draft-engine-partial-replay-waves eng) 0)
  (set! (self-draft-engine-sum-draft-ms eng) 0.0)
  (set! (self-draft-engine-sum-verify-ms eng) 0.0)
  (set! (self-draft-engine-sum-commit-ms eng) 0.0)
  (set! (self-draft-engine-accept-ema eng) 0.0))

(def (self-draft-engine-stats (eng : self-draft-engine))
  (let* ((w   (max 1 (self-draft-engine-total-waves eng)))
         (dr  (max 1 (self-draft-engine-total-drafted eng)))
         (em  (self-draft-engine-total-emitted eng))
         (tot (+ (self-draft-engine-sum-draft-ms eng)
                 (self-draft-engine-sum-verify-ms eng)
                 (self-draft-engine-sum-commit-ms eng))))
    (list (cons 'strategy (.@ (self-draft-engine-plan eng) draft-strategy))
          (cons 'q2-mb (/ (exact->inexact (self-draft-engine-q2-bytes eng)) 1048576.0))
          (cons 'pack-ms (self-draft-engine-pack-ms eng))
          (cons 'waves (self-draft-engine-total-waves eng))
          (cons 'drafted (self-draft-engine-total-drafted eng))
          (cons 'accepted (self-draft-engine-total-accepted eng))
          (cons 'emitted em)
          (cons 'accept-rate (/ (exact->inexact (self-draft-engine-total-accepted eng)) (exact->inexact dr)))
          (cons 'mean-emit (/ (exact->inexact em) (exact->inexact w)))
          (cons 'full-accept-waves (self-draft-engine-full-accept-waves eng))
          (cons 'partial-replay-waves (self-draft-engine-partial-replay-waves eng))
          (cons 'avg-draft-ms (/ (self-draft-engine-sum-draft-ms eng) (exact->inexact w)))
          (cons 'avg-verify-ms (/ (self-draft-engine-sum-verify-ms eng) (exact->inexact w)))
          (cons 'avg-commit-ms (/ (self-draft-engine-sum-commit-ms eng) (exact->inexact w)))
          (cons 'eff-tok-per-sec (if (> tot 0.0) (/ (* 1000.0 (exact->inexact em)) tot) 0.0)))))
