;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 7 × Law 8 Root-Exact Per-Layer Holographic MoE Co-Router Driver
;;; (`runtime/decode/holographic-moe-corouter.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs:
;;;   - `HolographicMoeCoRoutingSafety.lean` (Theorems HM-0..HM-6 & `[RED-NEG-HM-1..5]`)
;;;   - `IcsHolographicMoeCoRoutingSpec.lean` (`LeanPoo.Quint` dual `Protocol` + 4 delta mutants).
;;;
;;; Architectural Properties:
;;;   - Model-blind discovery over any compiled `gpu-program`: scans all
;;;     `+mg-op-router-topk+` ops (`op[0] = 8`), allocating ONLY two tiny GPU
;;;     buffers on MoE models (`n_moe_layers * 64 B` per-layer holographic
;;;     bitmap + `16 B` silicon stats = `1,936 B` total on 30-layer Gemma-4;
;;;     `supported? = #f` & `0 B` GPU alloc on dense models like OpenJEV-4B!).
;;;   - Reuses existing GPU library slot `+gqa-certified-super32-lib-slot+` (slot 2)
;;;     via `emit-gqa-certified-super32-f16-msl` (ZERO new GPU lib slots!).
;;;   - Governed continuously by `InformationCertificate.` (NO binary Dual Mode,
;;;     NO hardcoded model/expert tables):
;;;       - `ZeroUlpExactCert.` (`eps = 0`) => emits ZERO dispatches, `100%` exact.
;;;       - `ArgmaxInvariantCert.` / `BoundedKlCert.` at `4 <= B <= 16` =>
;;;         1-CB `post-op-hook` `kont_holo_moe_coroute_b` with:
;;;           * fail-closed linear-prefill protection (`emmu_plan->is_tree == 0` -> no-op),
;;;           * unconditional `0-ULP` spine lock (`b < spine_rows` read-only + exact bucket invariance),
;;;           * per-layer Law 8 holographic affinity priority (`holo_layer_masks[ml * 8 + (e >> 6)]`),
;;;           * Law 7 Axiom II certified per-row surviving routing-mass floor rescue.
;;;   - Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes, ZERO mutable globals.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-mix-int-le +fnv64-offset+)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast
                 emit-gqa-certified-super32-f16-msl)
        "certified-super32-driver.ss"
        "device-program.ss"
        "graph-dispatch-encoder.ss")

(export
  +holo-moe-mask-words-per-layer+
  +holo-moe-max-experts+
  (struct-out holographic-moe-layer)
  (struct-out holographic-moe-corouter)
  holographic-moe-corouter-discover!
  holographic-moe-corouter-free!
  holographic-moe-corouter-set-certificate!
  holographic-moe-corouter-set-spine-rows!
  holographic-moe-corouter-upload-coords!
  holographic-moe-corouter-clear-coords!
  holographic-moe-corouter-reset-silicon-stats!
  holographic-moe-corouter-read-silicon-stats!
  holographic-moe-corouter-install!
  holographic-moe-corouter-restore!
  with-holographic-moe-corouter
  holographic-moe-corouter-stats
  HolographicMoeCoRouter.)

(def +holo-moe-mask-words-per-layer+ 8)
(def +holo-moe-max-experts+          512)
(def +holo-moe-stats-words+          4)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%compute-moe-fingerprint (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)) => :integer
  (let* ((h0 (fnv64-mix-int-le +fnv64-offset+ n-layers))
         (h1 (fnv64-mix-int-le h0 n-experts))
         (h2 (fnv64-mix-int-le h1 top-k)))
    (if (= h2 0) 1 h2)))

(defstruct holographic-moe-layer
  ((moe-layer-idx : :fixnum)
   (op-idx        : :fixnum)
   (top-ids-bid   : :fixnum)
   (top-w-bid     : :fixnum)
   (n-experts     : :fixnum)
   (top-k         : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#holographic-moe-layer)

(defstruct holographic-moe-corouter
  (prog
   (supported?        : :boolean)
   (n-moe-layers      : :fixnum)
   (n-experts         : :fixnum)
   (top-k             : :fixnum)
   (model-fingerprint : :integer)
   (p-coroute         : :fixnum)
   (mask-buf-id       : :fixnum)
   (mask-buf-bytes    : :fixnum)
   (stats-buf-id      : :fixnum)
   (mask-host-u8      : :u8vector)
   (stats-u32         : :u32vector)
   (layers            : :vector)
   layers-by-op
   certificate
   (spine-rows        : :fixnum)
   (holo-active?      : :boolean)
   (allow-linear?     : :boolean)
   (cert-epoch        : :fixnum)
   (holo-coord-count  : :fixnum)
   (mask-uploads      : :fixnum)
   (emitted-dispatches : :fixnum)
   (freed?            : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#holographic-moe-corouter)

(def (%ensure-corouter-pso! prog) => :fixnum
  (let ((existing (:- (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+
                                             "kont_holo_moe_coroute_b" -1 0 0 0 0) :fixnum)))
    (if (fx>= existing 0)
      existing
      (let* ((msl (emit-gqa-certified-super32-f16-msl))
             (rc  (:- (gpu-prog-load-library! prog +gqa-certified-super32-lib-slot+ msl 1) :fixnum)))
        (if (fx< rc 0)
          -1
          (:- (gpu-prog-resolve-pso! prog +gqa-certified-super32-lib-slot+
                                     "kont_holo_moe_coroute_b" -1 0 0 0 0) :fixnum))))))

;; Model-blind discovery across compiled `gpu-program` ops.
;; Returns a live `holographic-moe-corouter` (`supported? = #f` & `0 B` GPU alloc on dense models).
(def (holographic-moe-corouter-discover!
       prog
       certificate:   (cert ZeroUlpExactCert.)
       spine-rows:    (spine-rows : :fixnum := 1)
       allow-linear?: (allow-linear? : :boolean := #f)) => holographic-moe-corouter
  (let ((c (coerce-information-certificate cert)))
    (if (not prog)
      (make-holographic-moe-corouter
        #f #f 0 0 0 1 -1 -1 0 -1 (make-u8vector 0 0) (make-u32vector 0 0)
        (make-vector 0 #f) (make-hash-table) c (fxmax 1 spine-rows) #f allow-linear? 1 0 0 0 #t)
      (let* ((nops (gpu-prog-op-count prog))
             (meta (make-u32vector 40 0))
             (found '())
             (max-e 0)
             (max-k 0))
        (let lp ((i 0) (ml 0))
          (when (fx< i nops)
            (gpu-prog-read-op prog i meta)
            (if (fx= (u32vector-ref meta 0) +mg-op-router-topk+)
              (let ((b-ids (u32vector-ref meta 2))
                    (b-w   (u32vector-ref meta 3))
                    (ne    (u32vector-ref meta 26))
                    (tk    (u32vector-ref meta 27)))
                (set! max-e (fxmax max-e ne))
                (set! max-k (fxmax max-k tk))
                (set! found (cons (list ml i b-ids b-w ne tk) found))
                (lp (fx+ i 1) (fx+ ml 1)))
              (lp (fx+ i 1) ml))))
        (let* ((ord    (reverse found))
               (nl     (length ord))
               (fp     (%compute-moe-fingerprint nl max-e max-k))
               (moe?   (and (fx> nl 0) (fx> max-k 0) (fx> max-e 0) (fx<= max-e +holo-moe-max-experts+)))
               (pso    (if moe? (%ensure-corouter-pso! prog) -1))
               (mbytes (if (and moe? (fx>= pso 0))
                         (fx* nl +holo-moe-mask-words-per-layer+ 8)
                         0))
               (mbuf   (if (fx> mbytes 0) (gpu-prog-alloc-raw-buf! prog mbytes 0) -1))
               (sbuf   (if (fx>= mbuf 0) (gpu-prog-alloc-raw-buf! prog (fx* +holo-moe-stats-words+ 4) 0) -1))
               (ok?    (and moe? (fx>= pso 0) (fx>= mbuf 0) (fx>= sbuf 0))))
          ;; Clean up partial alloc on failure
          (when (and (not ok?) (fx>= mbuf 0)) (gpu-prog-free-buf! prog mbuf))
          (when (and (not ok?) (fx>= sbuf 0)) (gpu-prog-free-buf! prog sbuf))
          (let* ((lvec  (make-vector nl #f))
                 (by-op (make-hash-table))
                 (hu8   (make-u8vector (if ok? mbytes 0) 0))
                 (su32  (make-u32vector (if ok? +holo-moe-stats-words+ 0) 0)))
            (when ok?
              (gpu-prog-write-u8! prog mbuf 0 hu8 mbytes)
              (gpu-prog-write-u32! prog sbuf 0 su32 +holo-moe-stats-words+))
            (for-each
              (lambda (e)
                (let* ((ml  (car e))
                       (oi  (cadr e))
                       (bid (caddr e))
                       (bw  (cadddr e))
                       (ne  (car (cddddr e)))
                       (tk  (cadr (cddddr e)))
                       (rec (make-holographic-moe-layer ml oi bid bw ne tk)))
                  (vector-set! lvec ml rec)
                  (hash-put! by-op oi rec)))
              ord)
            (make-holographic-moe-corouter
              prog ok? nl max-e max-k fp
              (if ok? pso -1)
              (if ok? mbuf -1) (if ok? mbytes 0)
              (if ok? sbuf -1)
              hu8 su32 lvec by-op
              c (fxmax 1 spine-rows) #f allow-linear? 1 0 0 0 (not ok?))))))))

(def (holographic-moe-corouter-free! (cr : holographic-moe-corouter)) => :boolean
  (using (c cr :- holographic-moe-corouter)
    (if c.freed?
      #t
      (begin
        (when (and c.prog (fx>= c.mask-buf-id 0))
          (gpu-prog-free-buf! c.prog c.mask-buf-id))
        (when (and c.prog (fx>= c.stats-buf-id 0))
          (gpu-prog-free-buf! c.prog c.stats-buf-id))
        (set! c.mask-buf-id -1)
        (set! c.stats-buf-id -1)
        (set! c.freed? #t)
        #t))))

(def (holographic-moe-corouter-set-certificate! (cr : holographic-moe-corouter) cert) => :void
  (using (c cr :- holographic-moe-corouter)
    (set! c.certificate (coerce-information-certificate cert))
    (set! c.cert-epoch (fx+ c.cert-epoch 1))
    (void)))

(def (holographic-moe-corouter-set-spine-rows! (cr : holographic-moe-corouter) (spine-rows : :fixnum)) => :void
  (using (c cr :- holographic-moe-corouter)
    (set! c.spine-rows (fxmax 1 spine-rows))
    (set! c.cert-epoch (fx+ c.cert-epoch 1))
    (void)))

;; Pack and upload per-layer `(layer . expert)` coordinates from Law 8
;; `HolographicCoRoutingBridge.` or live `HolographicRouterTap.` into the
;; contiguous `n_moe_layers * 64 B` GPU bitmap ONCE per `OrgContext` region wake-up.
;; Returns the number of valid unique `(layer . expert)` bits uploaded.
(def (holographic-moe-corouter-upload-coords!
       (cr : holographic-moe-corouter)
       (coords : :list)) => :fixnum
  (using (c cr :- holographic-moe-corouter)
    (if (or (not c.supported?) c.freed? (fx< c.mask-buf-id 0))
      0
      (let* ((u8      c.mask-host-u8)
             (n-lay   c.n-moe-layers)
             (n-exp   (fxmin c.n-experts +holo-moe-max-experts+))
             (was-on? c.holo-active?)
             (set-cnt 0))
        (u8vector-fill! u8 0)
        (for-each
          (lambda (coord)
            (when (and (pair? coord) (fixnum? (car coord)) (fixnum? (cdr coord)))
              (let ((ml (:- (car coord) :fixnum))
                    (ex (:- (cdr coord) :fixnum)))
                (when (and (fx>= ml 0) (fx< ml n-lay) (fx>= ex 0) (fx< ex n-exp))
                  (let* ((word-idx (fx+ (fx* ml +holo-moe-mask-words-per-layer+)
                                        (fxarithmetic-shift-right ex 6)))
                         (bit-in-w (fxand ex 63))
                         (byte-off (fx+ (fx* word-idx 8) (fxarithmetic-shift-right bit-in-w 3)))
                         (bit-mask (fxarithmetic-shift-left 1 (fxand bit-in-w 7)))
                         (old-b    (u8vector-ref u8 byte-off)))
                    (when (fx= (fxand old-b bit-mask) 0)
                      (u8vector-set! u8 byte-off (fxior old-b bit-mask))
                      (set! set-cnt (fx+ set-cnt 1))))))))
          coords)
        (gpu-prog-write-u8! c.prog c.mask-buf-id 0 u8 c.mask-buf-bytes)
        (set! c.holo-coord-count set-cnt)
        (set! c.holo-active? (fx> set-cnt 0))
        (set! c.mask-uploads (fx+ c.mask-uploads 1))
        ;; Only bump `cert-epoch` when `holo-active?` transitions `#f <-> #t`; steady-state
        ;; `OrgContext` region switches overwrite `mask-buf` in-place with ZERO tape recompile!
        (when (not (eq? was-on? c.holo-active?))
          (set! c.cert-epoch (fx+ c.cert-epoch 1)))
        set-cnt))))

(def (holographic-moe-corouter-clear-coords! (cr : holographic-moe-corouter)) => :void
  (holographic-moe-corouter-upload-coords! cr '())
  (void))

(def (holographic-moe-corouter-reset-silicon-stats! (cr : holographic-moe-corouter)) => :void
  (using (c cr :- holographic-moe-corouter)
    (when (and c.supported? (not c.freed?) (fx>= c.stats-buf-id 0))
      (do ((i 0 (fx+ i 1))) ((fx= i +holo-moe-stats-words+))
        (u32vector-set! c.stats-u32 i 0))
      (gpu-prog-write-u32! c.prog c.stats-buf-id 0 c.stats-u32 +holo-moe-stats-words+)))
  (void))

;; Read 4 live GPU silicon counters: `(values raw-unique kept-unique holo-kept mass-rescues)`.
(def (holographic-moe-corouter-read-silicon-stats! (cr : holographic-moe-corouter))
  (using (c cr :- holographic-moe-corouter)
    (if (or (not c.supported?) c.freed? (fx< c.stats-buf-id 0))
      (values 0 0 0 0)
      (begin
        (gpu-prog-read-u32! c.prog c.stats-buf-id 0 c.stats-u32 +holo-moe-stats-words+)
        (values (u32vector-ref c.stats-u32 0)
                (u32vector-ref c.stats-u32 1)
                (u32vector-ref c.stats-u32 2)
                (u32vector-ref c.stats-u32 3))))))

;; Install 1-CB `post-op-hook` firing `kont_holo_moe_coroute_b` immediately after
;; `+mg-op-router-topk+` whenever `4 <= B <= 16` AND certificate is non-exact (`budget > 0`).
;; - Under `ZeroUlpExactCert.`: emits ZERO dispatches, NEVER calls `ndy!`, `100%` exact.
;; - Under `ArgmaxInvariantCert.` / `BoundedKlCert.`: calls `ndy!` so exact-`B` tapes
;;   cache cleanly under `ekey` (`0` stale-`B` aliasing on `M-Cone` compaction `B = 8 -> 5`),
;;   and binds `emmu_plan` for fail-closed GPU `is_tree == 0` prompt prefill protection!
(def (holographic-moe-corouter-install!
       (tenc : graph-tape-encoder)
       (cr   : holographic-moe-corouter))
  (let ((prev (graph-tape-encoder-post-op-hook tenc)))
    (using (c cr :- holographic-moe-corouter)
      (when (and c.supported? (not c.freed?) (fx>= c.p-coroute 0))
        (let ((prev-fn (and prev (cdr prev)))
              (tag     (list 'holographic-moe-corouter
                             c.n-moe-layers c.mask-buf-id c.cert-epoch
                             c.holo-active? c.spine-rows c.allow-linear?
                             (and prev (car prev)))))
          (graph-tape-set-post-op-hook!
            tenc
            tag
            (lambda (j op B emit-t ndy!)
              (when (and (fx>= B 4) (fx<= B 16)
                         (fx= (u32vector-ref op 0) +mg-op-router-topk+)
                         (not (.@ c.certificate exact-zero-ulp?)))
                (let ((lay (hash-get c.layers-by-op j)))
                  (when (holographic-moe-layer? lay)
                    (using (l lay :- holographic-moe-layer)
                      (let* ((bud   (cert-moe-corouting-budget
                                      c.certificate B l.top-k l.n-experts c.spine-rows))
                             (floor (cert-moe-corouting-mass-floor-q16 c.certificate))
                             (flags (fxior (if c.holo-active? 1 0)
                                           (if c.allow-linear? 2 0))))
                        (when (fx> bud 0)
                          (ndy!)
                          (emit-t c.p-coroute 1 1 1 32 1 1
                                  `((0 ,(%h-dev l.top-ids-bid))
                                    (1 ,(%h-dev l.top-w-bid))
                                    (2 ,(%h-dev c.mask-buf-id))
                                    (3 ,(%h-dev (%active-plan-buf c.prog)))
                                    (4 ,(%h-dev c.stats-buf-id)))
                                  `((5 ,B ,l.top-k ,l.n-experts ,l.moe-layer-idx)
                                    (6 ,bud ,c.spine-rows ,flags ,floor)))
                          (set! c.emitted-dispatches (fx+ c.emitted-dispatches 1))))))))
              (when prev-fn (prev-fn j op B emit-t ndy!)))))
        (graph-tape-invalidate-tapes! tenc)))
    prev))

(def (holographic-moe-corouter-restore! (tenc : graph-tape-encoder) prev) => :void
  (if prev
    (graph-tape-set-post-op-hook! tenc (car prev) (cdr prev))
    (graph-tape-clear-post-op-hook! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (with-holographic-moe-corouter
       (tenc : graph-tape-encoder)
       (cr   : holographic-moe-corouter)
       thunk)
  (let ((prev (holographic-moe-corouter-install! tenc cr)))
    (try
      (thunk)
      (finally
        (holographic-moe-corouter-restore! tenc prev)))))

(def (holographic-moe-corouter-stats (cr : holographic-moe-corouter)) => :list
  (using (c cr :- holographic-moe-corouter)
    (let-values (((raw kept holo resc) (holographic-moe-corouter-read-silicon-stats! cr)))
      `((supported?         . ,c.supported?)
        (n-moe-layers       . ,c.n-moe-layers)
        (n-experts          . ,c.n-experts)
        (top-k              . ,c.top-k)
        (model-fingerprint  . ,c.model-fingerprint)
        (certificate-kind   . ,(.@ c.certificate kind))
        (spine-rows         . ,c.spine-rows)
        (holo-active?       . ,c.holo-active?)
        (holo-coord-count   . ,c.holo-coord-count)
        (mask-buf-bytes     . ,c.mask-buf-bytes)
        (mask-uploads       . ,c.mask-uploads)
        (emitted-dispatches . ,c.emitted-dispatches)
        (hw-raw-unique      . ,raw)
        (hw-kept-unique     . ,kept)
        (hw-holo-kept       . ,holo)
        (hw-mass-rescues    . ,resc)
        (freed?             . ,c.freed?)))))

(.def (HolographicMoeCoRouter. self [])
  role:                'law-seven-eight-root-exact-per-layer-holographic-moe-corouter
  lib-slot:            +gqa-certified-super32-lib-slot+
  spine-zero-ulp?:     #t
  discover!:           holographic-moe-corouter-discover!
  free!:               holographic-moe-corouter-free!
  set-certificate!:    holographic-moe-corouter-set-certificate!
  set-spine-rows!:     holographic-moe-corouter-set-spine-rows!
  upload-coords!:      holographic-moe-corouter-upload-coords!
  clear-coords!:       holographic-moe-corouter-clear-coords!
  reset-silicon-stats!: holographic-moe-corouter-reset-silicon-stats!
  read-silicon-stats!: holographic-moe-corouter-read-silicon-stats!
  install!:            holographic-moe-corouter-install!
  restore!:            holographic-moe-corouter-restore!
  with-corouter:       with-holographic-moe-corouter
  stats:               holographic-moe-corouter-stats)
