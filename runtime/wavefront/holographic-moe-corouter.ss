;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 1 × Law 7 × Law 8 Root-Exact Per-Layer Holographic + Self-Healing
;;; 2-Wave Rolling SLC MoE Co-Router Driver
;;; (`runtime/wavefront/holographic-moe-corouter.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs:
;;;   - `HolographicMoeCoRoutingSafety.lean` (Theorems HM-0..HM-6 & `[RED-NEG-HM-1..5]`)
;;;   - `EntropyCertifiedSlcCoRoutingSafety.lean` (Theorems EC-0..EC-5 & `[RED-NEG-EC-1..5]`)
;;;   - `IcsHolographicMoeCoRoutingSpec.lean` & `IcsEntropyCertifiedSlcCoRoutingSpec.lean`
;;;     (`LeanPoo.Quint` unbounded `Protocol` trace soundness + 8 kernel-checked mutants).
;;;
;;; Architectural Properties:
;;;   - Model-blind discovery over any compiled `gpu-program`: scans all
;;;     `+mg-op-router-topk+` ops (`op[0] = 8`), allocating ONLY two tiny GPU
;;;     buffers on MoE models (`3 * n_moe_layers * 64 B` 3-plane mask buffer +
;;;     `(8 + n_moe_layers) * 4 B` stats/wave-seq buffer = `5,912 B < 6 KiB` on
;;;     30-layer Gemma-4; `supported? = #f` & `0 B` GPU alloc on dense models!).
;;;   - 3-Plane Non-Aliased GPU Mask (`Theorems EC-3a/3b & EC-4a/4b`):
;;;       Plane 0: Law 8 `OrgContext / ISO GQL` Semantic Hologram (RO on GPU, `+100.0`)
;;;       Plane 1 & 2: Zero-host-sync 2-wave rolling SLC working-set ring (`+40.0`),
;;;       strictly self-evicting within 2 waves (`ZERO` stale lock-in!).
;;;   - 100% Dyadic Tape Caching (`Theorem EC-2a`): passes certificate-only `alpha_q16`
;;;     and patches `B_imm` in-place via `tape-patch-record-batch-mul!` (ZERO `ndy!`,
;;;     ZERO tape recompiles across `M-Cone` trailing compaction `B = 8 -> 7 -> 6 -> 5`!).
;;;   - Reuses existing GPU library slot `+gqa-certified-super32-lib-slot+` (slot 2).
;;;   - Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes, ZERO mutable globals.

(import (only-in :clan/poo/object .def .@)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-mix-int-le +fnv64-offset+)
        (only-in :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill
                 nd9-gpu-corouter-admissible?)
        :tao3k/kontinuum/runtime/epistemic-attention/information-certificate
        (only-in :tao3k/kontinuum/kernel/tile-pipeline/features/msl-staging/super-block-certified-attn-ast
                 emit-gqa-certified-super32-f16-msl)
        "certified-super32-driver.ss"
        "device-program.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss")

(export
  +holo-moe-mask-words-per-layer+
  +holo-moe-mask-planes+
  +holo-moe-max-experts+
  (struct-out holographic-moe-layer)
  (struct-out holographic-moe-corouter)
  holographic-moe-corouter-discover!
  holographic-moe-corouter-free!
  holographic-moe-corouter-set-certificate!
  holographic-moe-corouter-set-spine-rows!
  holographic-moe-corouter-set-slc-ring-enabled!
  holographic-moe-corouter-upload-coords!
  holographic-moe-corouter-clear-coords!
  holographic-moe-corouter-clear-slc-ring!
  holographic-moe-corouter-reset-silicon-stats!
  holographic-moe-corouter-read-full-silicon-stats!
  holographic-moe-corouter-install!
  holographic-moe-corouter-restore!
  with-holographic-moe-corouter
  holographic-moe-corouter-stats
  HolographicMoeCoRouter.)

(def +holo-moe-mask-words-per-layer+ 8)
(def +holo-moe-mask-planes+          3)
(def +holo-moe-max-experts+          512)
(def +holo-moe-stats-header-words+   8)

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
   (plane-bytes       : :fixnum)
   (mask-buf-bytes    : :fixnum)
   (stats-buf-id      : :fixnum)
   (stats-words       : :fixnum)
   (mask-host-u8      : :u8vector)
   (slc-zero-u8       : :u8vector)
   (stats-u32         : :u32vector)
   (layers            : :vector)
   layers-by-op
   certificate
   (spine-rows        : :fixnum)
   (holo-active?      : :boolean)
   (slc-ring-enabled? : :boolean)
   (allow-linear?     : :boolean)
   (cert-epoch        : :fixnum)
   (holo-coord-count  : :fixnum)
   (mask-uploads      : :fixnum)
   (slc-ring-clears   : :fixnum)
   (emitted-dispatches : :fixnum)
   (freed?            : :boolean)
   ;; Appended at tail for binary ABI safety (`Theorem ZM-1b`): `16 B` GPU `ctrl_buf`
   ;; (`[alpha_q16, spine_rows, flags_pack, min_q16]`) -> ZERO CPU tape recompiles!
   (ctrl-buf-id       : :fixnum)
   (ctrl-u32          : :u32vector))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#holographic-moe-corouter)

(def (%write-corouter-ctrl! (c : holographic-moe-corouter)) => :void
  (when (and c.supported? (not c.freed?) (fx>= c.ctrl-buf-id 0))
    (let* ((ex?   (and (.@ c.certificate exact-zero-ulp?) #t))
           (a-q16 (if ex? 0 (cert-moe-corouting-alpha-q16 c.certificate)))
           (floor (if ex? 65536 (cert-moe-corouting-mass-floor-q16 c.certificate)))
           (flags (fxior (if c.holo-active? 1 0)
                         (if c.allow-linear? 2 0)
                         (if c.slc-ring-enabled? 4 0)
                         (fxarithmetic-shift-left (fxand c.n-moe-layers #xFFFF) 8))))
      (u32vector-set! c.ctrl-u32 0 a-q16)
      (u32vector-set! c.ctrl-u32 1 c.spine-rows)
      (u32vector-set! c.ctrl-u32 2 flags)
      (u32vector-set! c.ctrl-u32 3 floor)
      (gpu-prog-write-u32! c.prog c.ctrl-buf-id 0 c.ctrl-u32 4)))
  (void))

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
       certificate:       (cert ZeroUlpExactCert.)
       spine-rows:        (spine-rows : :fixnum := 1)
       slc-ring-enabled?: (slc-ring-enabled? : :boolean := #t)
       allow-linear?:     (allow-linear? : :boolean := #f)) => holographic-moe-corouter
  (let ((c (coerce-information-certificate cert)))
    (if (not prog)
      (make-holographic-moe-corouter
        #f #f 0 0 0 1 -1 -1 0 0 -1 0
        (make-u8vector 0 0) (make-u8vector 0 0) (make-u32vector 0 0)
        (make-vector 0 #f) (make-hash-table) c (fxmax 1 spine-rows)
        #f slc-ring-enabled? allow-linear? 1 0 0 0 0 #t -1 (make-u32vector 4 0))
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
               (pbytes (if (and moe? (fx>= pso 0))
                         (fx* nl +holo-moe-mask-words-per-layer+ 8)
                         0))
               (mbytes (fx* pbytes +holo-moe-mask-planes+))
               (swords (if (and moe? (fx>= pso 0)) (fx+ +holo-moe-stats-header-words+ nl) 0))
               (mbuf   (if (fx> mbytes 0) (gpu-prog-alloc-raw-buf! prog mbytes 0) -1))
               (sbuf   (if (fx>= mbuf 0) (gpu-prog-alloc-raw-buf! prog (fx* swords 4) 0) -1))
               (cbuf   (if (fx>= sbuf 0) (gpu-prog-alloc-raw-buf! prog 16 0) -1))
               (ok?    (and moe? (fx>= pso 0) (fx>= mbuf 0) (fx>= sbuf 0) (fx>= cbuf 0))))
          (when (and (not ok?) (fx>= mbuf 0)) (gpu-prog-free-buf! prog mbuf))
          (when (and (not ok?) (fx>= sbuf 0)) (gpu-prog-free-buf! prog sbuf))
          (when (and (not ok?) (fx>= cbuf 0)) (gpu-prog-free-buf! prog cbuf))
          (let* ((lvec  (make-vector nl #f))
                 (by-op (make-hash-table))
                 (hu8   (make-u8vector (if ok? pbytes 0) 0))
                 (zu8   (make-u8vector (if ok? (fx* pbytes 2) 0) 0))
                 (su32  (make-u32vector (if ok? swords 0) 0))
                 (cu32  (make-u32vector 4 0)))
            (when ok?
              ;; Zero all 3 planes (Org Plane 0 + SLC Ring Planes 1 & 2) and stats/wave-seq buffer.
              (gpu-prog-write-u8! prog mbuf 0 hu8 pbytes)
              (gpu-prog-write-u8! prog mbuf pbytes zu8 (fx* pbytes 2))
              (gpu-prog-write-u32! prog sbuf 0 su32 swords))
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
            (let ((cr (make-holographic-moe-corouter
                        prog ok? nl max-e max-k fp
                        (if ok? pso -1)
                        (if ok? mbuf -1) (if ok? pbytes 0) (if ok? mbytes 0)
                        (if ok? sbuf -1) (if ok? swords 0)
                        hu8 zu8 su32 lvec by-op
                        c (fxmax 1 spine-rows) #f slc-ring-enabled? allow-linear? 1 0 0 0 0 (not ok?)
                        (if ok? cbuf -1) cu32)))
              (%write-corouter-ctrl! cr)
              cr)))))))

(def (holographic-moe-corouter-free! (cr : holographic-moe-corouter)) => :boolean
  (using (c cr :- holographic-moe-corouter)
    (if c.freed?
      #t
      (begin
        (when (and c.prog (fx>= c.mask-buf-id 0))
          (gpu-prog-free-buf! c.prog c.mask-buf-id))
        (when (and c.prog (fx>= c.stats-buf-id 0))
          (gpu-prog-free-buf! c.prog c.stats-buf-id))
        (when (and c.prog (fx>= c.ctrl-buf-id 0))
          (gpu-prog-free-buf! c.prog c.ctrl-buf-id))
        (set! c.mask-buf-id -1)
        (set! c.stats-buf-id -1)
        (set! c.ctrl-buf-id -1)
        (set! c.freed? #t)
        #t))))

(def (holographic-moe-corouter-set-certificate! (cr : holographic-moe-corouter) cert) => :void
  (using (c cr :- holographic-moe-corouter)
    (set! c.certificate (coerce-information-certificate cert))
    (set! c.cert-epoch (fx+ c.cert-epoch 1))
    (%write-corouter-ctrl! c)
    (void)))

(def (holographic-moe-corouter-set-spine-rows! (cr : holographic-moe-corouter) (spine-rows : :fixnum)) => :void
  (using (c cr :- holographic-moe-corouter)
    (set! c.spine-rows (fxmax 1 spine-rows))
    (set! c.cert-epoch (fx+ c.cert-epoch 1))
    (%write-corouter-ctrl! c)
    (void)))

(def (holographic-moe-corouter-set-slc-ring-enabled! (cr : holographic-moe-corouter) (on? : :boolean)) => :void
  (using (c cr :- holographic-moe-corouter)
    (when (not (eq? c.slc-ring-enabled? on?))
      (set! c.slc-ring-enabled? on?)
      (set! c.cert-epoch (fx+ c.cert-epoch 1))
      (%write-corouter-ctrl! c)))
  (void))

;; Pack and upload per-layer `(layer . expert)` coordinates into Plane 0 (`[0 .. plane-bytes)`)
;; ONLY (leaving Planes 1 & 2 rolling SLC ring intact unless `clear-slc-ring!` is called!).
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
        (gpu-prog-write-u8! c.prog c.mask-buf-id 0 u8 c.plane-bytes)
        (set! c.holo-coord-count set-cnt)
        (set! c.holo-active? (fx> set-cnt 0))
        (set! c.mask-uploads (fx+ c.mask-uploads 1))
        (when (not (eq? was-on? c.holo-active?))
          (set! c.cert-epoch (fx+ c.cert-epoch 1))
          (%write-corouter-ctrl! c))
        set-cnt))))

(def (holographic-moe-corouter-clear-coords! (cr : holographic-moe-corouter)) => :void
  (holographic-moe-corouter-upload-coords! cr '())
  (void))

;; Tenant/Turn Isolation (`IcsEntropyCertifiedSlcCoRoutingSpec` `neg4`):
;; Zeroes BOTH rolling SLC ring planes (`Plane 1` & `Plane 2`) AND per-layer wave parity
;; counters (`stats[8 .. 8+nl-1]`), guaranteeing ZERO cross-tenant bleed while preserving
;; Plane 0 (`OrgContext` semantic hologram) and telemetry header!
(def (holographic-moe-corouter-clear-slc-ring! (cr : holographic-moe-corouter)) => :void
  (using (c cr :- holographic-moe-corouter)
    (when (and c.supported? (not c.freed?) (fx>= c.mask-buf-id 0) (fx> c.plane-bytes 0))
      (gpu-prog-write-u8! c.prog c.mask-buf-id c.plane-bytes c.slc-zero-u8 (fx* c.plane-bytes 2))
      (when (and (fx>= c.stats-buf-id 0) (fx> c.n-moe-layers 0))
        (let ((z (make-u32vector c.n-moe-layers 0)))
          (gpu-prog-write-u32! c.prog c.stats-buf-id
                               (fx* +holo-moe-stats-header-words+ 4) z c.n-moe-layers)))
      (set! c.slc-ring-clears (fx+ c.slc-ring-clears 1))))
  (void))

(def (holographic-moe-corouter-reset-silicon-stats! (cr : holographic-moe-corouter)) => :void
  (using (c cr :- holographic-moe-corouter)
    (when (and c.supported? (not c.freed?) (fx>= c.stats-buf-id 0))
      (do ((i 0 (fx+ i 1))) ((fx= i +holo-moe-stats-header-words+))
        (u32vector-set! c.stats-u32 i 0))
      (gpu-prog-write-u32! c.prog c.stats-buf-id 0 c.stats-u32 +holo-moe-stats-header-words+)))
  (void))

;; Read 6 live GPU silicon counters:
;; `(values raw-unique kept-unique holo-org-kept mass-rescues slc-ring-kept slc-ring-writes)`.
(def (holographic-moe-corouter-read-full-silicon-stats! (cr : holographic-moe-corouter))
  (using (c cr :- holographic-moe-corouter)
    (if (or (not c.supported?) c.freed? (fx< c.stats-buf-id 0))
      (values 0 0 0 0 0 0)
      (begin
        (gpu-prog-read-u32! c.prog c.stats-buf-id 0 c.stats-u32 +holo-moe-stats-header-words+)
        (values (u32vector-ref c.stats-u32 0)
                (u32vector-ref c.stats-u32 1)
                (u32vector-ref c.stats-u32 2)
                (u32vector-ref c.stats-u32 3)
                (u32vector-ref c.stats-u32 4)
                (u32vector-ref c.stats-u32 5))))))

;; Install 1-CB 100% Dyadic Tape-Cached `post-op-hook` firing `kont_holo_moe_coroute_b`
;; immediately after `+mg-op-router-topk+` whenever `4 <= B <= 16` AND certificate is
;; non-exact (`alpha_q16 > 0`).
;; - Under `ZeroUlpExactCert.`: emits ZERO dispatches, `100%` exact.
;; - Under `ArgmaxInvariantCert.` / `BoundedKlCert.`: NEVER calls `ndy!` — passes
;;   certificate-only `alpha_q16` and patches `p0.x = B_imm` in-place via
;;   `tape-patch-record-batch-mul!` (`Theorem EC-2a`), achieving 100% dyadic tape
;;   cache hits across `M-Cone` trailing compaction (`B = 8 -> 7 -> 6 -> 5`)!
(def (holographic-moe-corouter-install!
       (tenc : graph-tape-encoder)
       (cr   : holographic-moe-corouter))
  (let ((prev (graph-tape-encoder-post-op-hook tenc)))
    (using (c cr :- holographic-moe-corouter)
      (when (and c.supported? (not c.freed?) (fx>= c.p-coroute 0))
        (let ((prev-fn (and prev (cdr prev)))
              ;; Zero-Recompile Tag (`Theorem ZM-1b`): omits mutable cert/holo/SLC fields;
              ;; `kont_holo_moe_coroute_b` reads live `16 B` `ctrl_buf` on every wave!
              (tag     (list 'holographic-moe-corouter
                             c.n-moe-layers c.mask-buf-id c.ctrl-buf-id
                             (and prev (car prev)))))
          (graph-tape-set-post-op-hook!
            tenc
            tag
            (lambda (j op B emit-t ndy!)
              (when (and (nd9-gpu-corouter-admissible? (graph-tape-has-range-submit-hook? tenc) B)
                         (fx= (u32vector-ref op 0) +mg-op-router-topk+))
                (let ((lay (hash-get c.layers-by-op j)))
                  (when (holographic-moe-layer? lay)
                    (using (l lay :- holographic-moe-layer)
                      (let* ((col  (graph-tape-encoder-patch-col tenc))
                             (base (emit-t c.p-coroute 1 1 1 32 1 1
                                           `((0 ,(%h-dev l.top-ids-bid))
                                             (1 ,(%h-dev l.top-w-bid))
                                             (2 ,(%h-dev c.mask-buf-id))
                                             (3 ,(%h-dev (%active-plan-buf c.prog)))
                                             (4 ,(%h-dev c.stats-buf-id))
                                             (5 ,(%h-dev c.ctrl-buf-id)))
                                           `((6 ,B ,l.top-k ,l.n-experts ,l.moe-layer-idx)))))
                        (when col
                          (tape-patch-record-batch-mul! col (fx+ base 176) 1))
                        (set! c.emitted-dispatches (fx+ c.emitted-dispatches 1)))))))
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
    (let-values (((raw kept holo resc slc swr)
                  (holographic-moe-corouter-read-full-silicon-stats! cr)))
      `((supported?         . ,c.supported?)
        (n-moe-layers       . ,c.n-moe-layers)
        (n-experts          . ,c.n-experts)
        (top-k              . ,c.top-k)
        (model-fingerprint  . ,c.model-fingerprint)
        (certificate-kind   . ,(.@ c.certificate kind))
        (alpha-q16          . ,(cert-moe-corouting-alpha-q16 c.certificate))
        (spine-rows         . ,c.spine-rows)
        (holo-active?       . ,c.holo-active?)
        (slc-ring-enabled?  . ,c.slc-ring-enabled?)
        (holo-coord-count   . ,c.holo-coord-count)
        (mask-buf-bytes     . ,c.mask-buf-bytes)
        (stats-buf-bytes    . ,(fx* c.stats-words 4))
        (mask-uploads       . ,c.mask-uploads)
        (slc-ring-clears    . ,c.slc-ring-clears)
        (emitted-dispatches . ,c.emitted-dispatches)
        (hw-raw-unique      . ,raw)
        (hw-kept-unique     . ,kept)
        (hw-holo-kept       . ,holo)
        (hw-slc-ring-kept   . ,slc)
        (hw-slc-ring-writes . ,swr)
        (hw-mass-rescues    . ,resc)
        (freed?             . ,c.freed?)))))

(.def (HolographicMoeCoRouter. self [])
  role:                   'law-one-seven-eight-root-exact-holographic-slc-moe-corouter
  lib-slot:               +gqa-certified-super32-lib-slot+
  spine-zero-ulp?:        #t
  dyadic-tape-cached?:    #t
  discover!:              holographic-moe-corouter-discover!
  free!:                  holographic-moe-corouter-free!
  set-certificate!:       holographic-moe-corouter-set-certificate!
  set-spine-rows!:        holographic-moe-corouter-set-spine-rows!
  set-slc-ring-enabled!:  holographic-moe-corouter-set-slc-ring-enabled!
  upload-coords!:         holographic-moe-corouter-upload-coords!
  clear-coords!:          holographic-moe-corouter-clear-coords!
  clear-slc-ring!:        holographic-moe-corouter-clear-slc-ring!
  reset-silicon-stats!:   holographic-moe-corouter-reset-silicon-stats!
  read-full-stats!:       holographic-moe-corouter-read-full-silicon-stats!
  install!:               holographic-moe-corouter-install!
  restore!:               holographic-moe-corouter-restore!
  with-corouter:          with-holographic-moe-corouter
  stats:                  holographic-moe-corouter-stats)
