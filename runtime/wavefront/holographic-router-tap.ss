;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Law 8 Single-CB Read-Only GPU MoE Router Top-K Telemetry Tap
;;; (`runtime/wavefront/holographic-router-tap.ss`, RFC-0006 & ADR-0246).
;;;
;;; Formal Proofs: `HolographicContextParameterCoRoutingSafety.lean`
;;; (Theorems HC-1, HC-2, HC-4, HC-7).
;;;
;;; Architectural Properties:
;;;   - Model-blind discovery over any compiled `gpu-program`: scans all
;;;     `+mg-op-router-topk+` ops (`op[0] = 8`), binding a single contiguous
;;;     GPU tap buffer (`n_moe_layers * top_k * 4` bytes; e.g. `960 B` total on
;;;     30-layer `K = 8` MoE, `0 B` & `#f` on dense models).
;;;   - ZERO new GPU shaders, ZERO extra GPU lib slots, ZERO extra Command
;;;     Buffers, ZERO per-token host sync: reuses `mg_oopp_copy_rows_b` (slot 1)
;;;     via `graph-tape-set-post-op-hook!` in the SAME decode CB while keeping
;;;     compiled tapes `100%` cache-hit across streaming tokens.
;;;   - Strictly read-only (`0-ULP` Target Distribution Sanctity): NEVER writes
;;;     to `b-top-ids`, `b-top-w`, KV caches, or logits.
;;;   - Leak-free explicit `holographic-router-tap-free!`.
;;;   - Strictly ZERO C/FFI imports, ZERO `Any`, ZERO raw mutexes, ZERO mutable globals.

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/ops/hash-ops fnv64-mix-int-le +fnv64-offset+)
        "device-program.ss"
        "graph-dispatch-encoder.ss")

(export
  (struct-out holographic-router-layer)
  (struct-out holographic-router-tap)
  holographic-router-tap-discover!
  holographic-router-tap-free!
  holographic-router-tap-install!
  holographic-router-tap-restore!
  with-holographic-router-tap
  holographic-router-tap-read-coords!
  holographic-router-tap-stats
  HolographicRouterTap.)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(defstruct holographic-router-layer
  ((moe-layer-idx : :fixnum)
   (op-idx        : :fixnum)
   (top-ids-bid   : :fixnum)
   (n-experts     : :fixnum)
   (top-k         : :fixnum)
   (tap-byte-off  : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#holographic-router-layer)

(defstruct holographic-router-tap
  (prog
   (supported?        : :boolean)
   (n-moe-layers      : :fixnum)
   (n-experts         : :fixnum)
   (top-k             : :fixnum)
   (stride-words      : :fixnum)
   (model-fingerprint : :integer)
   (p-copy-rows       : :fixnum)
   (tap-buf-id        : :fixnum)
   (tap-buf-bytes     : :fixnum)
   (read-u32          : :u32vector)
   (layers            : :vector)
   layers-by-op
   (tapped-dispatches : :fixnum)
   (host-reads        : :fixnum)
   (freed?            : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#holographic-router-tap)

(def (%compute-model-fingerprint (n-layers : :fixnum) (n-experts : :fixnum) (top-k : :fixnum)) => :integer
  (let* ((h0 (fnv64-mix-int-le +fnv64-offset+ n-layers))
         (h1 (fnv64-mix-int-le h0 n-experts))
         (h2 (fnv64-mix-int-le h1 top-k)))
    (if (= h2 0) 1 h2)))

;; Model-blind discovery across compiled `gpu-program` ops.
;; Returns a live `holographic-router-tap` (`supported? = #f` & `0 B` GPU alloc on dense models).
(def (holographic-router-tap-discover! prog) => holographic-router-tap
  (if (not prog)
    (make-holographic-router-tap
      #f #f 0 0 0 0 1 -1 -1 0 (make-u32vector 0 0) (make-vector 0 #f) (make-hash-table) 0 0 #t)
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
                  (ne    (u32vector-ref meta 26))
                  (tk    (u32vector-ref meta 27)))
              (set! max-e (fxmax max-e ne))
              (set! max-k (fxmax max-k tk))
              (set! found (cons (list ml i b-ids ne tk) found))
              (lp (fx+ i 1) (fx+ ml 1)))
            (lp (fx+ i 1) ml))))
      (let* ((ord (reverse found))
             (nl  (length ord))
             (fp  (%compute-model-fingerprint nl max-e max-k))
             ;; `mg_oopp_copy_rows_b` copies `H / 4` float4s (`16 B`-aligned).
             (stride-w (fxmax 4 (fx* (fxquotient (fx+ max-k 3) 4) 4)))
             (copy-ok? (and (fx> nl 0) (fx>= max-k 4) (fx= (fxmodulo max-k 4) 0)))
             (p-cp     (if copy-ok? (gpu-prog-resolve-pso! prog 1 "mg_oopp_copy_rows_b" -1 0 0 0 0) -1))
             (tbytes   (if (and copy-ok? (fx>= p-cp 0)) (fx* nl stride-w 4) 0))
             (tbuf     (if (fx> tbytes 0) (gpu-prog-alloc-raw-buf! prog tbytes 0) -1))
             (ok?      (and copy-ok? (fx>= p-cp 0) (fx>= tbuf 0)))
             (lvec     (make-vector nl #f))
             (by-op    (make-hash-table)))
        (for-each
          (lambda (e)
            (let* ((ml   (car e))
                   (oi   (cadr e))
                   (bid  (caddr e))
                   (ne   (cadddr e))
                   (tk   (car (cddddr e)))
                   (boff (fx* ml stride-w 4))
                   (rec  (make-holographic-router-layer ml oi bid ne tk boff)))
              (vector-set! lvec ml rec)
              (hash-put! by-op oi rec)))
          ord)
        (make-holographic-router-tap
          prog ok? nl max-e max-k stride-w fp
          p-cp tbuf (if ok? tbytes 0)
          (make-u32vector (if ok? (fx* nl stride-w) 0) 0)
          lvec by-op 0 0 (not ok?))))))

(def (holographic-router-tap-free! (tap : holographic-router-tap)) => :boolean
  (using (t tap :- holographic-router-tap)
    (if t.freed?
      #t
      (begin
        (when (and t.prog (fx>= t.tap-buf-id 0))
          (gpu-prog-free-buf! t.prog t.tap-buf-id))
        (set! t.tap-buf-id -1)
        (set! t.freed? #t)
        #t))))

;; Install 1-CB read-only `post-op-hook` tapping primary spine row 0 of every
;; `+mg-op-router-topk+` across ALL `B >= 1` (`B = 1`, `Trace-JIT`, `Tree Verify`,
;; `M-Cone`! — `BatchedCertifiedSuper32AndStackSafety.lean` Theorem BC-6).
;; Never calls `ndy!`, so compiled decode tapes remain `100%` cached across tokens.
(def (holographic-router-tap-install! (tenc : graph-tape-encoder) (tap : holographic-router-tap))
  (let ((prev (graph-tape-encoder-post-op-hook tenc)))
    (using (t tap :- holographic-router-tap)
      (when (and t.supported? (not t.freed?))
        (let ((prev-fn (and prev (cdr prev))))
          (graph-tape-set-post-op-hook!
            tenc
            (list 'holographic-router-tap t.n-moe-layers t.tap-buf-id (and prev (car prev)))
            (lambda (j op B emit-t ndy!)
              (when (and (fx>= B 1) (fx<= B 16) (fx= (u32vector-ref op 0) +mg-op-router-topk+))
                (let ((lay (hash-get t.layers-by-op j)))
                  (when (holographic-router-layer? lay)
                    (using (l lay :- holographic-router-layer)
                      (when (and (fx>= l.top-k 4) (fx= (fxmodulo l.top-k 4) 0))
                        (emit-t t.p-copy-rows 1 1 1 256 1 1
                                `((0 ,(%h-dev l.top-ids-bid))
                                  (1 ,(%h-dev t.tap-buf-id) ,l.tap-byte-off))
                                `((2 ,l.top-k)))
                        (set! t.tapped-dispatches (fx+ t.tapped-dispatches 1)))))))
              (when prev-fn (prev-fn j op B emit-t ndy!)))))
        (graph-tape-invalidate-tapes! tenc)))
    prev))

(def (holographic-router-tap-restore! (tenc : graph-tape-encoder) prev) => :void
  (if prev
    (graph-tape-set-post-op-hook! tenc (car prev) (cdr prev))
    (graph-tape-clear-post-op-hook! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

(def (with-holographic-router-tap (tenc : graph-tape-encoder) (tap : holographic-router-tap) thunk)
  (let ((prev (holographic-router-tap-install! tenc tap)))
    (try
      (thunk)
      (finally
        (holographic-router-tap-restore! tenc prev)))))

;; Single post-turn / checkpoint read of the `n_moe_layers * stride_words` tap buffer.
;; Returns a validated list of `(layer . expert)` pairs (`0 <= expert < n_experts`).
(def (holographic-router-tap-read-coords! (tap : holographic-router-tap)) => :list
  (using (t tap :- holographic-router-tap)
    (if (or (not t.supported?) t.freed? (fx< t.tap-buf-id 0))
      '()
      (let* ((total-w (u32vector-length t.read-u32)))
        (gpu-prog-read-u32! t.prog t.tap-buf-id 0 t.read-u32 total-w)
        (set! t.host-reads (fx+ t.host-reads 1))
        (let llp ((ml 0) (acc '()))
          (if (fx>= ml t.n-moe-layers)
            (reverse acc)
            (let* ((lay  (:- (vector-ref t.layers ml) holographic-router-layer))
                   (tk   (holographic-router-layer-top-k lay))
                   (ne   (holographic-router-layer-n-experts lay))
                   (base (fx* ml t.stride-words)))
              (let klp ((k 0) (a2 acc))
                (if (fx>= k tk)
                  (llp (fx+ ml 1) a2)
                  (let ((eid (u32vector-ref t.read-u32 (fx+ base k))))
                    (klp (fx+ k 1)
                         (if (and (fx>= eid 0) (fx< eid ne))
                           (cons (cons ml eid) a2)
                           a2))))))))))))

(def (holographic-router-tap-stats (tap : holographic-router-tap)) => :list
  (using (t tap :- holographic-router-tap)
    `((supported?        . ,t.supported?)
      (n-moe-layers      . ,t.n-moe-layers)
      (n-experts         . ,t.n-experts)
      (top-k             . ,t.top-k)
      (model-fingerprint . ,t.model-fingerprint)
      (tap-buf-bytes     . ,t.tap-buf-bytes)
      (tapped-dispatches . ,t.tapped-dispatches)
      (host-reads        . ,t.host-reads)
      (freed?            . ,t.freed?))))

(.def (HolographicRouterTap. self [])
  role:          'single-cb-readonly-moe-router-topk-observer
  zero-ulp-safe?: #t
  discover!:     holographic-router-tap-discover!
  free!:         holographic-router-tap-free!
  install!:      holographic-router-tap-install!
  restore!:      holographic-router-tap-restore!
  with-tap:      with-holographic-router-tap
  read-coords!:  holographic-router-tap-read-coords!
  stats:         holographic-router-tap-stats)
