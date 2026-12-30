;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Runtime Certified S-Tile-Lang Super-Wave & CLOS-MOP Dispatch Planner
;;; (`kernel/tile-schedule/superwave-dispatch-planner.ss`).
;;;
;;; Wires `STileLang.` 7-gate Proof-Carrying Super-Waves, 3-stage Persistent
;;; Decoder-Layer Wave Graphs (`compile-persistent-layer-superwave`), and all
;;; 7 CLOS-MOP operator planners (`linear`, `glu`, `attn`, `lmhead`,
;;; `recurrent`, `norm-rope`, `moe-route`) into the runtime scheduling path
;;; with:
;;;   1. Flat zero-POO immutable hotpath plan records (O(1) generation-checked
;;;      atomic COW cache hit — zero POO dispatch per token).
;;;   2. Fail-closed 7-gate certification invariant (rejected certificates NEVER
;;;      enter the hotpath cache; cache pollution = 0).
;;;   3. Automatic epoch invalidation via `flush-superwave-dispatch-cache!`
;;;      coupled to `flush-tile-dispatch-cache!` and quiescent catalog hot-swaps.
;;;   4. 120Hz VSync micro-quantum admission (`solve-vsync-persistent-layer-wave-plan`)
;;;      with exact multi-layer launch & HBM conservation accounting.
;;;
;;; Mechanically certified by
;;; `dev/proofs/lean/STileLang/RuntimeSuperwaveDispatchSoundness.lean` (Thms 1–5).
;;; Strictly `KERNEL_IMPORTS_HIGHER = 0`, ZERO C/FFI, ZERO `eval`, ZERO `Any`,
;;; ZERO raw mutexes.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/atomic
        (only-in :clan/poo/object .o .@ .call .ref .all-slots object?)
        :tao3k/kontinuum/std/algorithms/pareto-overlap-model
        :tao3k/kontinuum/kernel/s-tile-lang/interface
        "./tile-dispatch-cost-model.ss")

(export
  (struct-out stile-mop-operator-bundle)
  (struct-out certified-superwave-dispatch-plan)
  (struct-out certified-layer-wave-dispatch-plan)
  (struct-out vsync-persistent-layer-decision)
  superwave-dispatch-cache-generation
  flush-superwave-dispatch-cache!
  superwave-dispatch-cache-stats
  resolve-stile-backend-for-target
  resolve-stile-npu-profile-for-target
  solve-stile-mop-operator-bundle
  solve-certified-superwave-dispatch-plan
  solve-persistent-layer-dispatch-plan
  solve-vsync-persistent-layer-wave-plan
  certified-superwave-dispatch-plan->hash
  certified-layer-wave-dispatch-plan->hash
  vsync-persistent-layer-decision->hash)

;; ---------------------------------------------------------------------------
;; 1. Flat Zero-POO Runtime Dispatch Plan Records
;; ---------------------------------------------------------------------------

(defstruct stile-mop-operator-bundle
  ((backend-sym    : :symbol)
   (linear-plan    : tile-linear-dispatch-plan)
   (glu-plan       : tile-glu-dispatch-plan)
   (attn-plan      : tile-attn-dispatch-plan)
   (lmhead-plan    : tile-lmhead-dispatch-plan)
   (recurrent-plan : tile-recurrent-dispatch-plan)
   (norm-rope-plan : tile-norm-rope-dispatch-plan)
   (moe-route-plan : tile-moe-route-dispatch-plan))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#stile-mop-operator-bundle)

(defstruct certified-superwave-dispatch-plan
  ((admitted?          : :boolean)
   (reason             : :symbol)
   (generation         : :fixnum)
   (op-kind            : :symbol)
   (profile-id         : :symbol)
   (quant-dtype        : :symbol)
   (m-dim              : :fixnum)
   (n-dim              : :fixnum)
   (k-dim              : :fixnum)
   (tile-m             : :fixnum)
   (tile-n             : :fixnum)
   (tile-k             : :fixnum)
   (grid-y             : :fixnum)
   (tail-split-active? : :boolean)
   (uflag-safe?        : :boolean)
   (wave-total-us      : :flonum)
   (sram-peak-ub-bytes : :fixnum)
   (sram-compression-x : :flonum)
   (fingerprint        : :string))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#certified-superwave-dispatch-plan)

(defstruct certified-layer-wave-dispatch-plan
  ((admitted?            : :boolean)
   (reason               : :symbol)
   (generation           : :fixnum)
   (layer-id             : :symbol)
   (profile-id           : :symbol)
   (backend-sym          : :symbol)
   (quant-dtype          : :symbol)
   (m-dim                : :fixnum)
   (n-dim                : :fixnum)
   (k-dim                : :fixnum)
   (grid-y               : :fixnum)
   (stage-count          : :fixnum)
   (unfused-launches     : :fixnum)
   (persistent-launches  : :fixnum)
   (eliminated-launches  : :fixnum)
   (eliminated-hbm-bytes : :fixnum)
   (hbm-reduction-x      : :flonum)
   (persistent-us        : :flonum)
   (unfused-us           : :flonum)
   (layer-speedup-x      : :flonum)
   (sram-compression-x   : :flonum)
   (ub-peak-bytes        : :fixnum)
   (fingerprint          : :string)
   (mop-bundle           : :t))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#certified-layer-wave-dispatch-plan)

(defstruct vsync-persistent-layer-decision
  ((admitted?                  : :boolean)
   (reason                     : :symbol)
   (generation                 : :fixnum)
   (slice-us                   : :fixnum)
   (in-flight-cmdbufs          : :fixnum)
   (fixed-overhead-us          : :fixnum)
   (n-layers                   : :fixnum)
   (model-unfused-launches     : :fixnum)
   (model-persistent-launches  : :fixnum)
   (model-eliminated-launches  : :fixnum)
   (model-eliminated-hbm-bytes : :integer)
   (layer-plan                 : certified-layer-wave-dispatch-plan))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#vsync-persistent-layer-decision)

;; ---------------------------------------------------------------------------
;; 2. Wait-Free Generation-Checked Atomic COW Hotpath Caches
;; ---------------------------------------------------------------------------

(def +superwave-cache-gen-box+   (make-atomic-fxbox 1))
(def +superwave-op-cache-box+    (make-atomic-box (make-hash-table)))
(def +superwave-layer-cache-box+ (make-atomic-box (make-hash-table)))
(def +superwave-cache-hits-box+  (make-atomic-fxbox 0))
(def +superwave-cache-miss-box+  (make-atomic-fxbox 0))
(def +superwave-cache-rej-box+   (make-atomic-fxbox 0))
(def +superwave-cache-max-ents+  128)

(def (superwave-dispatch-cache-generation) => :fixnum
  (:- (atomic-fxbox-ref +superwave-cache-gen-box+ (memory-order acquire)) :fixnum))

(def (flush-superwave-dispatch-cache!) => :fixnum
  (atomic-box-set! +superwave-op-cache-box+ (make-hash-table) (memory-order release))
  (atomic-box-set! +superwave-layer-cache-box+ (make-hash-table) (memory-order release))
  (fx+ (:- (atomic-fxbox-fetch-add! +superwave-cache-gen-box+ 1 (memory-order acquire-release))
           :fixnum)
       1))

(def (superwave-dispatch-cache-stats)
  (let ((op-ht    (atomic-box-ref +superwave-op-cache-box+ (memory-order acquire)))
        (layer-ht (atomic-box-ref +superwave-layer-cache-box+ (memory-order acquire))))
    (hash ("generation"    (superwave-dispatch-cache-generation))
          ("hits"          (atomic-fxbox-ref +superwave-cache-hits-box+ (memory-order acquire)))
          ("misses"        (atomic-fxbox-ref +superwave-cache-miss-box+ (memory-order acquire)))
          ("rejections"    (atomic-fxbox-ref +superwave-cache-rej-box+ (memory-order acquire)))
          ("op_entries"    (hash-length op-ht))
          ("layer_entries" (hash-length layer-ht)))))

(def (%cow-cache-put! box key val) => :void
  (let lp ()
    (let* ((cur (atomic-box-ref box (memory-order acquire)))
           (nxt (if (fx>= (hash-length cur) +superwave-cache-max-ents+)
                  (make-hash-table)
                  (hash-copy cur))))
      (hash-put! nxt key val)
      (unless (eq? (atomic-box-compare-and-swap! box cur nxt (memory-order acquire-release)) cur)
        (lp))))
  (void))

;; ---------------------------------------------------------------------------
;; 3. Data-Driven Backend & SKU Physics Resolution
;; ---------------------------------------------------------------------------

(def (%sym-contains? (s : :symbol) (needle : :string)) => :boolean
  (let* ((hay (symbol->string s))
         (hl  (string-length hay))
         (nl  (string-length needle)))
    (if (and (fx>= hl nl)
             (let lp ((i 0))
               (cond
                 ((fx> (fx+ i nl) hl) #f)
                 ((string=? (substring hay i (fx+ i nl)) needle) #t)
                 (else (lp (fx+ i 1))))))
      #t
      #f)))

(def (%extract-target-sym target) => :symbol
  (let ((res
          (cond
            ((symbol? target) target)
            ((string? target) (string->symbol target))
            ((object? target)
             (let ((slots (.all-slots target)))
               (cond
                 ((memq 'backend-sym slots) (.ref target 'backend-sym))
                 ((memq 'platform-id slots) (.ref target 'platform-id))
                 ((memq 'profile-id slots)  (.ref target 'profile-id))
                 ((memq 'name slots)
                  (let ((nm (.ref target 'name)))
                    (cond ((symbol? nm) nm)
                          ((string? nm) (string->symbol nm))
                          (else 'metal))))
                 (else 'metal))))
            (else 'metal))))
    (cond
      ((symbol? res) res)
      ((string? res) (string->symbol res))
      (else 'metal))))

(def (resolve-stile-backend-for-target target)
  (if (and (object? target) (memq 'execution-model (.all-slots target)))
    target
    (let ((s (%extract-target-sym target)))
      (cond
        ((or (%sym-contains? s "ascend") (%sym-contains? s "davinci")
             (%sym-contains? s "npu") (%sym-contains? s "910"))
         AscendPipeTileLowering.)
        ((or (%sym-contains? s "cuda") (%sym-contains? s "hopper")
             (%sym-contains? s "blackwell") (%sym-contains? s "nvidia"))
         CudaTileLowering.)
        ((or (%sym-contains? s "rocm") (%sym-contains? s "cdna")
             (%sym-contains? s "mi300") (%sym-contains? s "amd-gpu"))
         RocmTileLowering.)
        ((%sym-contains? s "vulkan")
         VulkanTileLowering.)
        (else
         MetalTileLowering.)))))

(def (resolve-stile-npu-profile-for-target target) => :symbol
  (let ((s (%extract-target-sym target)))
    (cond
      ((%sym-contains? s "910b")   'ascend-910b)
      ((%sym-contains? s "910c")   'ascend-910c)
      ((%sym-contains? s "tpu")    'tpu-v5e)
      ((%sym-contains? s "xdna")   'xdna2)
      ((%sym-contains? s "ascend") 'ascend-910c)
      (else                        'ascend-910c))))

(def (%dtype->stile-wfmt (dt : :symbol))
  (case dt
    ((q4_0-packed q4gpu) Q4_0PackedWeightFormat.)
    ((bf16 f16 fp16 bf16-native) Bf16NativeWeightFormat.)
    (else Q4_0RawWeightFormat.)))

(def (%dtype->superwave-qdt (dt : :symbol)) => :symbol
  (case dt
    ((q2_lm64 q2_k) 'q2_lm64)
    ((fp16 f16 bf16 fp32 f32) 'fp16)
    (else 'q4_0)))

;; ---------------------------------------------------------------------------
;; 4. Unified 7-Planner CLOS-MOP Operator Bundle (Zero-Cond Multi-Dispatch)
;; ---------------------------------------------------------------------------

(def (solve-stile-mop-operator-bundle
       target dtype-or-id
       (B : :fixnum) (N : :fixnum) (K : :fixnum)
       n-q-heads:   (n-q : :fixnum := 16)
       n-kv-heads:  (n-kv : :fixnum := 4)
       head-dim:    (hd : :fixnum := 128)
       n-experts:   (n-exp : :fixnum := 8)
       top-k:       (top-k : :fixnum := 2)
       vocab-size:  (vocab : :fixnum := 65536)
       seq-len:     (seq-len : :fixnum := 64)
       has-gate?:   (has-gate? : :boolean := #t)
       mamba2?:     (mamba2? : :boolean := #f)
       sliding-win?: (sw? : :boolean := #f))
  => stile-mop-operator-bundle
  (let* ((bk      (resolve-stile-backend-for-target target))
         (dt      (ggml-wire-dtype->symbol dtype-or-id))
         (wfmt    (%dtype->stile-wfmt dt))
         (b-safe  (fxmax 1 B))
         (n-safe  (fxmax 16 N))
         (k-safe  (fxmax 16 K))
         (reg     (resolve-tile-batch-regime b-safe))
         (attn-tp (if sw? BidirSwAttnTopology. BidirFullAttnTopology.))
         (attn-rg (resolve-tile-attn-regime #t #t (if (fx> b-safe 8) 2 1)))
         (lm-mode (resolve-tile-lmhead-mode #t (eq? wfmt Q4_0PackedWeightFormat.) #t))
         (rec-md  (resolve-tile-recurrent-mode (fxmax 1 seq-len) mamba2?))
         (nr-md   (resolve-tile-norm-rope-mode has-gate? #t))
         (moe-md  (resolve-tile-moe-route-mode b-safe (fxmax 1 n-exp))))
    (make-stile-mop-operator-bundle
      (.@ bk backend-sym)
      ((.@ STileLang. .plan-linear)    bk wfmt reg n-safe k-safe b-safe #t 0)
      ((.@ STileLang. .plan-glu)       bk wfmt reg n-safe b-safe)
      ((.@ STileLang. .plan-attn)      bk attn-tp attn-rg (fxmax 1 n-q) (fxmax 1 n-kv) b-safe)
      ((.@ STileLang. .plan-lmhead)    bk lm-mode reg (fxmax 64 vocab) (fxmax 1 (fxquotient vocab 64)) b-safe #t)
      ((.@ STileLang. .plan-recurrent) bk rec-md reg b-safe (fxmax 1 seq-len) (fxmax 1 n-q) (fxmax 16 hd))
      ((.@ STileLang. .plan-norm-rope) bk nr-md b-safe (fxmax 1 n-q) (fxmax 16 hd) 4)
      ((.@ STileLang. .plan-moe-route) bk moe-md b-safe (fxmax 1 n-exp) (fxmax 1 top-k) n-safe))))

;; ---------------------------------------------------------------------------
;; 5. Generation-Checked Certified Super-Wave & Persistent-Layer Planners
;; ---------------------------------------------------------------------------

(def (%regrid-superwave-plan (p : certified-superwave-dispatch-plan) (B : :fixnum))
  => certified-superwave-dispatch-plan
  (using (x p :- certified-superwave-dispatch-plan)
    (let* ((tm (fxmax 1 x.tile-m))
           (gy (%cdiv B tm)))
      (if (and (fx= B x.m-dim) (fx= gy x.grid-y))
        p
        (make-certified-superwave-dispatch-plan
          x.admitted? x.reason x.generation x.op-kind x.profile-id x.quant-dtype
          B x.n-dim x.k-dim x.tile-m x.tile-n x.tile-k gy
          x.tail-split-active? x.uflag-safe? x.wave-total-us
          x.sram-peak-ub-bytes x.sram-compression-x x.fingerprint)))))

(def (%regrid-layer-plan (p : certified-layer-wave-dispatch-plan) (B : :fixnum))
  => certified-layer-wave-dispatch-plan
  (using (x p :- certified-layer-wave-dispatch-plan)
    (let ((gy (%cdiv B 16)))
      (if (and (fx= B x.m-dim) (fx= gy x.grid-y))
        p
        (make-certified-layer-wave-dispatch-plan
          x.admitted? x.reason x.generation x.layer-id x.profile-id x.backend-sym x.quant-dtype
          B x.n-dim x.k-dim gy x.stage-count x.unfused-launches x.persistent-launches
          x.eliminated-launches x.eliminated-hbm-bytes x.hbm-reduction-x
          x.persistent-us x.unfused-us x.layer-speedup-x x.sram-compression-x
          x.ub-peak-bytes x.fingerprint x.mop-bundle)))))

(def (solve-certified-superwave-dispatch-plan
       target (op-kind : :symbol) dtype-or-id
       (B : :fixnum) (N : :fixnum) (K : :fixnum)
       epilogue-vec: (epi : :symbol := 'silu-vrec-nr)
       npu-profile:  (npu-prof-opt #f))
  => certified-superwave-dispatch-plan
  (let ((gen (superwave-dispatch-cache-generation)))
    (if (not (and (fx> B 0) (fx> N 0) (fx> K 0)))
      (begin
        (atomic-fxbox-fetch-add! +superwave-cache-rej-box+ 1 (memory-order relaxed))
        (make-certified-superwave-dispatch-plan
          #f 'invalid-superwave-dimensions gen op-kind 'unknown 'q4_0
          B N K 16 16 16 0 #f #f +inf.0 0 1.0 ""))
      (let* ((prof-id (or npu-prof-opt (resolve-stile-npu-profile-for-target target)))
             (dt      (ggml-wire-dtype->symbol dtype-or-id))
             (qdt     (%dtype->superwave-qdt dt))
             (b-cls   (if (fx<= B 64) (%dyadic-batch-class B) B))
             (key     (list gen op-kind prof-id qdt epi b-cls N K))
             (hit     (hash-get (atomic-box-ref +superwave-op-cache-box+ (memory-order acquire)) key)))
        (if (and (certified-superwave-dispatch-plan? hit)
                 (fx= (certified-superwave-dispatch-plan-generation hit) gen)
                 (certified-superwave-dispatch-plan-admitted? hit))
          (begin
            (atomic-fxbox-fetch-add! +superwave-cache-hits-box+ 1 (memory-order relaxed))
            (%regrid-superwave-plan hit B))
          (begin
            (atomic-fxbox-fetch-add! +superwave-cache-miss-box+ 1 (memory-order relaxed))
            (let* ((cert ((.@ STileLang. .synthesize-superwave)
                          (.o op: op-kind
                              m-dim: b-cls n-dim: N k-dim: K
                              quant-dtype: qdt
                              epilogue-vec: epi
                              npu-profile: prof-id)))
                   (adm? (and (object? cert) (.@ cert admitted?))))
              (if (not adm?)
                (begin
                  (atomic-fxbox-fetch-add! +superwave-cache-rej-box+ 1 (memory-order relaxed))
                  (make-certified-superwave-dispatch-plan
                    #f (if (object? cert) (.@ cert reason) 'superwave-synthesis-failed)
                    gen op-kind prof-id qdt B N K 16 16 16 (%cdiv B 16)
                    #f #f +inf.0 0 1.0 ""))
                (let* ((wt   (.@ cert winner-tile))
                       (tm   (fxmax 1 (car wt)))
                       (tn   (fxmax 1 (cadr wt)))
                       (tk   (fxmax 1 (caddr wt)))
                       (g7   (.@ cert seven-gates))
                       (plan (make-certified-superwave-dispatch-plan
                               #t (.@ cert reason) gen op-kind (.@ cert profile-id) qdt
                               b-cls N K tm tn tk (%cdiv b-cls tm)
                               (.@ cert has-non16-tail?)
                               (.@ g7 tail-split-uflag-safe?)
                               (exact->inexact (.@ cert wave-total-us))
                               (.@ cert sram-peak-bytes)
                               (exact->inexact (.@ cert sram-compression-ratio))
                               (.@ cert certificate-fingerprint))))
                  (%cow-cache-put! +superwave-op-cache-box+ key plan)
                  (%regrid-superwave-plan plan B))))))))))

(def (solve-persistent-layer-dispatch-plan
       target (arch : :symbol) dtype-or-id
       (B : :fixnum) (N : :fixnum) (K : :fixnum)
       npu-profile: (npu-prof-opt #f)
       n-q-heads:   (n-q : :fixnum := 16)
       n-kv-heads:  (n-kv : :fixnum := 4)
       head-dim:    (hd : :fixnum := 128)
       n-experts:   (n-exp : :fixnum := 8)
       top-k:       (top-k : :fixnum := 2)
       vocab-size:  (vocab : :fixnum := 65536))
  => certified-layer-wave-dispatch-plan
  (let ((gen (superwave-dispatch-cache-generation)))
    (if (not (and (fx> B 0) (fx> N 0) (fx> K 0)))
      (begin
        (atomic-fxbox-fetch-add! +superwave-cache-rej-box+ 1 (memory-order relaxed))
        (make-certified-layer-wave-dispatch-plan
          #f 'invalid-layer-wave-dimensions gen arch 'unknown 'metal 'q4_0
          B N K 0 0 0 0 0 0 1.0 +inf.0 +inf.0 1.0 1.0 0 "" #f))
      (let* ((bk      (resolve-stile-backend-for-target target))
             (bsym    (.@ bk backend-sym))
             (prof-id (or npu-prof-opt (resolve-stile-npu-profile-for-target target)))
             (dt      (ggml-wire-dtype->symbol dtype-or-id))
             (qdt     (%dtype->superwave-qdt dt))
             (b-cls   (if (fx<= B 64) (%dyadic-batch-class B) B))
             (key     (list gen arch bsym prof-id qdt b-cls N K n-q n-kv hd n-exp top-k))
             (hit     (hash-get (atomic-box-ref +superwave-layer-cache-box+ (memory-order acquire)) key)))
        (if (and (certified-layer-wave-dispatch-plan? hit)
                 (fx= (certified-layer-wave-dispatch-plan-generation hit) gen)
                 (certified-layer-wave-dispatch-plan-admitted? hit))
          (begin
            (atomic-fxbox-fetch-add! +superwave-cache-hits-box+ 1 (memory-order relaxed))
            (%regrid-layer-plan hit B))
          (begin
            (atomic-fxbox-fetch-add! +superwave-cache-miss-box+ 1 (memory-order relaxed))
            (let* ((cert ((.@ STileLang. .compile-persistent-layer)
                          (.o layer-arch: arch
                              m-dim: b-cls n-dim: N k-dim: K
                              quant-dtype: qdt
                              npu-profile: prof-id)))
                   (adm? (and (object? cert) (.@ cert admitted?))))
              (if (not adm?)
                (begin
                  (atomic-fxbox-fetch-add! +superwave-cache-rej-box+ 1 (memory-order relaxed))
                  (make-certified-layer-wave-dispatch-plan
                    #f (if (object? cert) (.@ cert reason) 'persistent-layer-compile-failed)
                    gen arch prof-id bsym qdt B N K (%cdiv B 16)
                    0 0 0 0 0 1.0 +inf.0 +inf.0 1.0 1.0 0 "" #f))
                (let* ((mop  (solve-stile-mop-operator-bundle
                               bk dt b-cls N K
                               n-q-heads: n-q n-kv-heads: n-kv head-dim: hd
                               n-experts: n-exp top-k: top-k vocab-size: vocab
                               seq-len: b-cls))
                       (scs  (.@ cert stage-certificates))
                       (fp   (let lp ((rs scs) (acc (symbol->string (.@ cert layer-id))))
                               (if (null? rs)
                                 acc
                                 (lp (cdr rs)
                                     (string-append acc ":" (.@ (car rs) certificate-fingerprint))))))
                       (plan (make-certified-layer-wave-dispatch-plan
                               #t (.@ cert reason) gen (.@ cert layer-id) (.@ cert profile-id) bsym qdt
                               b-cls N K (%cdiv b-cls 16)
                               (.@ cert stage-count)
                               (.@ cert unfused-launches)
                               (.@ cert persistent-launches)
                               (.@ cert eliminated-launches)
                               (.@ cert eliminated-hbm-bytes)
                               (exact->inexact (.@ cert hbm-reduction-x))
                               (exact->inexact (.@ cert persistent-layer-us))
                               (exact->inexact (.@ cert unfused-layer-us))
                               (exact->inexact (.@ cert layer-speedup-x))
                               (exact->inexact (.@ cert layer-sram-compression-x))
                               (.@ cert layer-sram-peak-bytes)
                               fp
                               mop)))
                  (%cow-cache-put! +superwave-layer-cache-box+ key plan)
                  (%regrid-layer-plan plan B))))))))))

;; ---------------------------------------------------------------------------
;; 6. 120Hz VSync Micro-Quantum Persistent-Layer Wave Admission
;; ---------------------------------------------------------------------------

(def (solve-vsync-persistent-layer-wave-plan
       target (layer-arch : :symbol) dtype-or-id
       (B : :fixnum) (N : :fixnum) (K : :fixnum)
       n-layers:           (n-layers : :fixnum := 32)
       requested-slice-us: (req-slice-us : :fixnum := 1200)
       fixed-overhead-us:  (fixed-oh-us : :fixnum := 60)
       in-flight-cmdbufs:  (inflight-cb : :fixnum := 1)
       npu-profile:        (npu-prof-opt #f))
  => vsync-persistent-layer-decision
  (let* ((eff-layers (fxmax 1 n-layers))
         (slice-us   (clamp-vsync-slice-us req-slice-us))
         (plan       (solve-persistent-layer-dispatch-plan
                       target layer-arch dtype-or-id B N K
                       npu-profile: npu-prof-opt))
         (gen        (certified-layer-wave-dispatch-plan-generation plan))
         (cert-ok?   (certified-layer-wave-dispatch-plan-admitted? plan))
         (pers-us    (certified-layer-wave-dispatch-plan-persistent-us plan))
         (vsync-ok?  (and (fx> inflight-cb 0)
                          (fx>= fixed-oh-us 0)
                          (vsync-microquantum-admissible? slice-us inflight-cb fixed-oh-us)))
         (fits-ok?   (and cert-ok? (fl<= pers-us (exact->inexact slice-us))))
         (admit?     (and cert-ok? vsync-ok? fits-ok?))
         (why        (cond
                       (admit?          'admitted-vsync-persistent-layer)
                       ((not cert-ok?)  (certified-layer-wave-dispatch-plan-reason plan))
                       ((not vsync-ok?) 'vsync-microquantum-rejected)
                       (else            'persistent-layer-exceeds-vsync-slice)))
         (u-lch      (fx* eff-layers (certified-layer-wave-dispatch-plan-unfused-launches plan)))
         (p-lch      (fx* eff-layers (certified-layer-wave-dispatch-plan-persistent-launches plan)))
         (e-lch      (fx* eff-layers (certified-layer-wave-dispatch-plan-eliminated-launches plan)))
         (e-hbm      (* eff-layers (certified-layer-wave-dispatch-plan-eliminated-hbm-bytes plan))))
    (make-vsync-persistent-layer-decision
      admit? why gen slice-us inflight-cb fixed-oh-us eff-layers
      u-lch p-lch e-lch e-hbm plan)))

;; ---------------------------------------------------------------------------
;; 7. JSON-Safe Observability Serialization Helpers
;; ---------------------------------------------------------------------------

(def (certified-superwave-dispatch-plan->hash (p : certified-superwave-dispatch-plan))
  (using (x p :- certified-superwave-dispatch-plan)
    (hash ("admitted"           x.admitted?)
          ("reason"             (symbol->string x.reason))
          ("generation"         x.generation)
          ("op_kind"            (symbol->string x.op-kind))
          ("profile_id"         (symbol->string x.profile-id))
          ("quant_dtype"        (symbol->string x.quant-dtype))
          ("m_dim"              x.m-dim)
          ("n_dim"              x.n-dim)
          ("k_dim"              x.k-dim)
          ("tile_m"             x.tile-m)
          ("tile_n"             x.tile-n)
          ("tile_k"             x.tile-k)
          ("grid_y"             x.grid-y)
          ("tail_split_active"  x.tail-split-active?)
          ("uflag_safe"         x.uflag-safe?)
          ("wave_total_us"      x.wave-total-us)
          ("sram_peak_ub_bytes" x.sram-peak-ub-bytes)
          ("sram_compression_x" x.sram-compression-x)
          ("fingerprint"        x.fingerprint))))

(def (certified-layer-wave-dispatch-plan->hash (p : certified-layer-wave-dispatch-plan))
  (using (x p :- certified-layer-wave-dispatch-plan)
    (let ((ht (hash ("admitted"             x.admitted?)
                    ("reason"               (symbol->string x.reason))
                    ("generation"           x.generation)
                    ("layer_id"             (symbol->string x.layer-id))
                    ("profile_id"           (symbol->string x.profile-id))
                    ("backend_sym"          (symbol->string x.backend-sym))
                    ("quant_dtype"          (symbol->string x.quant-dtype))
                    ("m_dim"                x.m-dim)
                    ("n_dim"                x.n-dim)
                    ("k_dim"                x.k-dim)
                    ("grid_y"               x.grid-y)
                    ("stage_count"          x.stage-count)
                    ("unfused_launches"     x.unfused-launches)
                    ("persistent_launches"  x.persistent-launches)
                    ("eliminated_launches"  x.eliminated-launches)
                    ("eliminated_hbm_bytes" x.eliminated-hbm-bytes)
                    ("hbm_reduction_x"      x.hbm-reduction-x)
                    ("persistent_us"        x.persistent-us)
                    ("unfused_us"           x.unfused-us)
                    ("layer_speedup_x"      x.layer-speedup-x)
                    ("sram_compression_x"   x.sram-compression-x)
                    ("ub_peak_bytes"        x.ub-peak-bytes)
                    ("fingerprint"          x.fingerprint))))
      (when (stile-mop-operator-bundle? x.mop-bundle)
        (using (mb x.mop-bundle :- stile-mop-operator-bundle)
          (hash-put! ht "mop_kernels"
            (hash ("linear"    (symbol->string (tile-linear-dispatch-plan-kernel-sym mb.linear-plan)))
                  ("glu"       (symbol->string (tile-glu-dispatch-plan-kernel-sym mb.glu-plan)))
                  ("attn"      (symbol->string (tile-attn-dispatch-plan-kernel-sym mb.attn-plan)))
                  ("lmhead"    (symbol->string (tile-lmhead-dispatch-plan-proj-kernel-sym mb.lmhead-plan)))
                  ("recurrent" (symbol->string (tile-recurrent-dispatch-plan-kernel-sym mb.recurrent-plan)))
                  ("norm_rope" (symbol->string (tile-norm-rope-dispatch-plan-kernel-sym mb.norm-rope-plan)))
                  ("moe_route" (symbol->string (tile-moe-route-dispatch-plan-expert-kernel-sym mb.moe-route-plan)))))))
      ht)))

(def (vsync-persistent-layer-decision->hash (d : vsync-persistent-layer-decision))
  (using (x d :- vsync-persistent-layer-decision)
    (hash ("admitted"                   x.admitted?)
          ("reason"                     (symbol->string x.reason))
          ("generation"                 x.generation)
          ("slice_us"                   x.slice-us)
          ("in_flight_cmdbufs"          x.in-flight-cmdbufs)
          ("fixed_overhead_us"          x.fixed-overhead-us)
          ("n_layers"                   x.n-layers)
          ("model_unfused_launches"     x.model-unfused-launches)
          ("model_persistent_launches"  x.model-persistent-launches)
          ("model_eliminated_launches"  x.model-eliminated-launches)
          ("model_eliminated_hbm_bytes" x.model-eliminated-hbm-bytes)
          ("layer_plan"                 (certified-layer-wave-dispatch-plan->hash x.layer-plan)))))
