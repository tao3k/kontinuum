;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Multi-Layer Per-Layer Super32 Attention Envelope Bank & `graph-tape-encoder`
;;; Op-Rewriter with Sliding-Window Attention (SWA) Ring-Wrap Fail-Closed Guard.
;;;
;;; Namespace: :tao3k/kontinuum/runtime/wavefront/super32-graph-rewriter
;;;
;;; Grounded in:
;;;   - Lean 4: `dev/proofs/lean/persistent-cps-mimo/Super32AnnihilationSafety.lean` (`tao3k/lean-poo`)
;;;   - Quint:  `dev/proofs/quint/persistent-cps-mimo-trace-jit/persistent_cps_mimo_trace_jit.qnt`
;;;
;;; Architectural Properties:
;;;   - Model-blind discovery across arbitrary mixed SWA + Global `gpu-program` graphs
;;;     (ZERO hardcoded layer counts, head dimensions, or model names).
;;;   - Each attention layer maintains its own `(bounds-epoch, bounds-compaction-epoch,
;;;     indexed-n-kv, kv-cap, swa-window)` and `[K_min, K_max]` device envelope buffers.
;;;   - Any SWA ring wrap (`seq-len > kv-cap` or `swa-window > 0 && seq-len > swa-window`)
;;;     strictly fails closed to exact native attention without disturbing sibling Global layers.
;;;   - Strictly ZERO C/FFI imports, ZERO raw OS mutexes, ZERO new CLI flags or env vars.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u32s->u8v-le pack-gpu-dispatch-256b! tape-record-set-concurrent!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        "device-program.ss"
        "graph-dispatch-encoder.ss"
        "device-cps-annihilation-driver.ss")

(export
  +super32-max-head-dim+
  +super32-f16-max-head-dim+
  super32-layer-linear-unwrapped?
  super32-layer-incremental-admit?
  super32-layer-rewrite-admit?
  (struct-out super32-layer-slot)
  (struct-out super32-layer-bank)
  super32-layer-bank-create!
  super32-layer-bank-discover!
  super32-layer-bank-free!
  super32-layer-bank-sync-layer!
  super32-layer-bank-pack-sync-tape!
  super32-layer-bank-sync-all!
  super32-layer-bank-has-admissible-layer?
  super32-layer-bank-effective-cutoff
  super32-layer-bank-prepare-wave!
  super32-layer-bank-exec-layer!
  super32-layer-bank-install-rewriter!
  super32-layer-bank-restore-rewriter!
  with-super32-graph-rewriter
  super32-layer-bank-stats)

(def +super32-max-head-dim+     256)
(def +super32-f16-max-head-dim+ 512)

(def (%h-dev (bid : :fixnum)) => :fixnum
  (bitwise-ior +dev-buf-device+ bid))

(def (%u32-le (n : :integer)) => :u8vector
  (u32s->u8v-le (list (bitwise-and n #xFFFFFFFF))))

(def (%pack-tg! tape ci pso gx gy bx bufs imms)
  (pack-gpu-dispatch-256b! tape ci +dev-disp-tg+ pso gx gy 1 bx 1 1 bufs imms))

(def (%submit-and-wait! prog tape cnt) => :boolean
  (let ((tk (gpu-prog-submit-tape! prog tape cnt)))
    (if (< tk 0)
      #f
      (let ((rc (gpu-prog-wait-ticket! prog tk)))
        (gpu-prog-release-tickets! prog)
        (= rc 0)))))

;; ============================================================================
;; 1. Per-Layer SWA Ring-Wrap & Admission Predicates (Lean 4 Theorems 35 & 36)
;; ============================================================================

;; True iff layer KV storage `[0 .. seq-len)` is strictly linear (no SWA ring wrap).
(def (super32-layer-linear-unwrapped?
       (seq-len : :fixnum)
       (kv-cap : :fixnum)
       (swa-window : :fixnum)) => :boolean
  (and (fx>= seq-len 1)
       (fx<= seq-len kv-cap)
       (or (fx= swa-window 0)
           (fx<= seq-len swa-window))))

(defstruct super32-layer-slot
  ((layer-idx     : :fixnum)
   (op-idx        : :fixnum)
   (q-bid         : :fixnum)
   (k-bid         : :fixnum)
   (v-bid         : :fixnum)
   (o-bid         : :fixnum)
   (kmin-bid      : :fixnum)
   (kmax-bid      : :fixnum)
   (h-q           : :fixnum)
   (h-kv          : :fixnum)
   (head-dim      : :fixnum)
   (kv-cap        : :fixnum)
   (swa-window    : :fixnum)
   (scale-u32     : :integer)
   (gated-q       : :fixnum)
   (kv-dtype      : :symbol)
   (bounds-epoch            : :fixnum)
   (bounds-compaction-epoch : :fixnum)
   (indexed-n-kv            : :fixnum)
   (full-rebuilds           : :fixnum)
   (incremental-rebuilds    : :fixnum)
   (blocks-rebuilt          : :fixnum)
   (swa-wrap-skips          : :fixnum)
   (annihilated-waves       : :fixnum)
   (rewritten-waves         : :fixnum)
   (fallback-waves          : :fixnum)
   (total-blocks-skipped    : :fixnum)
   (total-blocks-eval       : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#super32-layer-slot)

(def (%slot-head-dim-ok? (s : super32-layer-slot)) => :boolean
  (if (eq? s.kv-dtype 'f16)
    (and (fx> s.head-dim 0)
         (fx<= s.head-dim +super32-f16-max-head-dim+)
         (fx= (fxmodulo s.head-dim 32) 0))
    (and (fx> s.head-dim 0)
         (fx<= s.head-dim +super32-max-head-dim+))))

;; Matches Lean 4 `super32LayerIncrementalAdmitted` (Theorem 35).
(def (super32-layer-incremental-admit?
       (slot : super32-layer-slot)
       (cur-compaction-epoch : :fixnum)
       (new-seq-len : :fixnum)) => :boolean
  (using (s slot :- super32-layer-slot)
    (and (super32-layer-linear-unwrapped? new-seq-len s.kv-cap s.swa-window)
         (%slot-head-dim-ok? s)
         (device-gqa-super32-incremental-admit?
           s.bounds-compaction-epoch cur-compaction-epoch s.bounds-epoch
           s.indexed-n-kv new-seq-len
           s.h-kv s.h-kv
           s.head-dim s.head-dim
           s.kv-cap s.kv-cap))))

;; Matches Lean 4 `super32LayerRewriteAdmitted` (Theorems 35, 36 & 44).
(def (super32-layer-rewrite-admit?
       (slot : super32-layer-slot)
       (cur-write-epoch : :fixnum)
       (cur-compaction-epoch : :fixnum)
       (seq-len : :fixnum)
       (batch : :fixnum)
       is-tree: (is-tree : :fixnum := 0)) => :boolean
  (using (s slot :- super32-layer-slot)
    (if (eq? s.kv-dtype 'f16)
      (device-gqa-super32-f16-admit?
        batch is-tree s.head-dim s.h-q s.h-kv seq-len s.kv-cap s.swa-window
        cur-write-epoch s.bounds-epoch
        cur-compaction-epoch s.bounds-compaction-epoch
        s.indexed-n-kv)
      (let ((n-blocks (fxquotient (fx+ seq-len 31) 32)))
        (and (fx= batch 1)
             (fx= is-tree 0)
             (super32-layer-linear-unwrapped? seq-len s.kv-cap s.swa-window)
             (%slot-head-dim-ok? s)
             (fx= s.indexed-n-kv seq-len)
             (device-gqa-super32-admit?
               cur-write-epoch s.bounds-epoch s.h-q s.h-kv s.head-dim n-blocks
               emuu-kv-compaction-epoch: cur-compaction-epoch
               bounds-compaction-epoch: s.bounds-compaction-epoch))))))

;; ============================================================================
;; 2. Multi-Layer Super32 Bank Struct, Model-Blind Discovery & Teardown
;; ============================================================================

(defstruct super32-layer-bank
  (prog
   driver
   (layers               : :vector)
   layers-by-op
   (cutoff-f32           : :flonum)
   (cumulative-cutoff?   : :boolean)
   (value-margin-f32     : :flonum)
   (sink-blocks          : :fixnum)
   (local-blocks         : :fixnum)
   (active-seq-len       : :fixnum)
   (spec-verify-bypasses : :fixnum)
   (freed?               : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#super32-layer-bank)

;; Compute effective IEEE-754 annihilation cutoff for `seq-len` (Lean 4 Theorem 38).
;; When `cumulative-cutoff?` is enabled, scales monotonically as
;; `max(cutoff-f32, +default-super32-cutoff-f32+ + value-margin + ln(max(1, seq-len)))`
;; to protect near-zero cancelled value coordinates across long-context growth without
;; double-counting an explicit floor `cutoff-f32`.
(def (super32-layer-bank-effective-cutoff (bank : super32-layer-bank) (seq-len : :fixnum)) => :flonum
  (using (b bank :- super32-layer-bank)
    (if b.cumulative-cutoff?
      (flmax b.cutoff-f32
             (super32-cumulative-cutoff seq-len
                                        base: +default-super32-cutoff-f32+
                                        value-margin: b.value-margin-f32))
      b.cutoff-f32)))

(def (%alloc-layer-slot! prog (lidx : :fixnum) spec)
  ;; `spec` = (vector op-idx q-bid k-bid v-bid o-bid h-q h-kv head-dim kv-cap swa-window scale-u32)
  (let* ((op-idx   (:- (vector-ref spec 0) :fixnum))
         (q-bid    (:- (vector-ref spec 1) :fixnum))
         (k-bid    (:- (vector-ref spec 2) :fixnum))
         (v-bid    (:- (vector-ref spec 3) :fixnum))
         (o-bid    (:- (vector-ref spec 4) :fixnum))
         (h-q      (:- (vector-ref spec 5) :fixnum))
         (h-kv     (:- (vector-ref spec 6) :fixnum))
         (head-dim (:- (vector-ref spec 7) :fixnum))
         (kv-cap   (:- (vector-ref spec 8) :fixnum))
         (swa-win  (:- (vector-ref spec 9) :fixnum))
         (sc-u32   (vector-ref spec 10))
         (gated-q  (if (fx> (vector-length spec) 11) (:- (vector-ref spec 11) :fixnum) 0))
         (dtype    (if (fx> (vector-length spec) 12) (:- (vector-ref spec 12) :symbol) 'f32))
         (cap-blks (fxquotient (fx+ kv-cap 31) 32))
         (elem-b   (if (eq? dtype 'f16) 2 4))
         (env-bytes (fx* h-kv cap-blks head-dim elem-b)))
    (when (or (fx<= h-q 0) (fx<= h-kv 0) (fx<= head-dim 0) (fx<= kv-cap 0))
      (error "super32-layer-bank: invalid layer dimensions" lidx h-q h-kv head-dim kv-cap))
    (let ((kmin-bid (gpu-prog-alloc-raw-buf! prog env-bytes 0))
          (kmax-bid (gpu-prog-alloc-raw-buf! prog env-bytes 0)))
      (when (or (< kmin-bid 0) (< kmax-bid 0))
        (when (>= kmin-bid 0) (gpu-prog-free-buf! prog kmin-bid))
        (when (>= kmax-bid 0) (gpu-prog-free-buf! prog kmax-bid))
        (error "super32-layer-bank: failed to allocate per-layer envelope buffers"
               lidx env-bytes kmin-bid kmax-bid))
      (make-super32-layer-slot
        lidx op-idx q-bid k-bid v-bid o-bid kmin-bid kmax-bid
        h-q h-kv head-dim kv-cap swa-win sc-u32 gated-q dtype
        0 0 0 0 0 0 0 0 0 0 0 0))))

;; Create a multi-layer Super32 bank from explicit layer descriptor vectors:
;;   `#(op-idx q-bid k-bid v-bid o-bid h-q h-kv head-dim kv-cap swa-window scale-u32)`
(def (super32-layer-bank-create!
       prog
       (drv : device-gqa-super32-driver)
       (layer-specs : :list)
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       cumulative-cutoff?: (cum-cut? : :boolean := #t)
       value-margin: (val-margin : :flonum := +default-super32-value-margin-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)) => super32-layer-bank
  (let* ((n (length layer-specs))
         (vec (make-vector n #f))
         (by-op (make-hash-table)))
    (let lp ((xs layer-specs) (i 0))
      (if (null? xs)
        (make-super32-layer-bank prog drv vec by-op cutoff cum-cut? val-margin
                                 sink-blks local-blks 0 0 #f)
        (let ((slot (%alloc-layer-slot! prog i (car xs))))
          (vector-set! vec i slot)
          (hash-put! by-op (super32-layer-slot-op-idx slot) slot)
          (lp (cdr xs) (fx+ i 1)))))))

;; Model-blind scan of any compiled `gpu-program` to build a per-layer Super32 bank
;; across all `+mg-op-gqa-attn+` ops. When `kv-dtype: 'auto`, inspects each layer's
;; actual allocated `kv_k` buffer byte size to distinguish real GGUF token-major FP16
;; (`half`, up to `head-dim = 512`) from head-major FP32 (`head-dim <= 128`).
(def (super32-layer-bank-discover!
       prog
       (drv : device-gqa-super32-driver)
       kv-dtype: (kv-dtype : :symbol := 'auto)
       cutoff: (cutoff : :flonum := +default-super32-cutoff-f32+)
       cumulative-cutoff?: (cum-cut? : :boolean := #t)
       value-margin: (val-margin : :flonum := +default-super32-value-margin-f32+)
       sink-blocks: (sink-blks : :fixnum := 2)
       local-blocks: (local-blks : :fixnum := 2)) => super32-layer-bank
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (bb   (gpu-program-buf-bytes prog))
         (meta (make-u32vector +gpu-op-meta-u32s+ 0))
         (specs
           (let lp ((i 0) (acc '()))
             (if (fx>= i nops)
               (reverse acc)
               (begin
                 (gpu-prog-read-op prog i meta)
                 (if (fx= (u32vector-ref meta 0) +mg-op-gqa-attn+)
                   (let* ((q-b    (u32vector-ref meta 1))
                          (k-b    (u32vector-ref meta 2))
                          (v-b    (u32vector-ref meta 3))
                          (o-b    (u32vector-ref meta 4))
                          (h-q    (u32vector-ref meta 25))
                          (h-kv   (u32vector-ref meta 26))
                          (d      (u32vector-ref meta 27))
                          (kcap   (u32vector-ref meta 28))
                          (gatedq (u32vector-ref meta 29))
                          (swa    (u32vector-ref meta 30))
                          (sc32   (u32vector-ref meta 33))
                          (kbytes (if (and (vector? bb) (fx>= k-b 0) (fx< k-b (vector-length bb)))
                                    (:- (vector-ref bb k-b) :fixnum)
                                    0))
                          (elems  (fx* kcap h-kv d))
                          (dtype  (cond
                                    ((eq? kv-dtype 'f16) 'f16)
                                    ((eq? kv-dtype 'f32) 'f32)
                                    ((and (fx> elems 0) (fx= kbytes (fx* elems 2))) 'f16)
                                    (else 'f32)))
                          (d-ok?  (if (eq? dtype 'f16)
                                    (and (fx> d 0) (fx<= d +super32-f16-max-head-dim+)
                                         (fx= (fxmodulo d 32) 0))
                                    (and (fx> d 0) (fx<= d +super32-max-head-dim+)))))
                     (if (and (fx> h-q 0) (fx> h-kv 0) d-ok?
                              (fx> kcap 0)
                              (fx= (fxmodulo h-q h-kv) 0))
                       (lp (fx+ i 1)
                           (cons (vector i q-b k-b v-b o-b h-q h-kv d kcap swa sc32 gatedq dtype) acc))
                       (lp (fx+ i 1) acc)))
                   (lp (fx+ i 1) acc)))))))
    (super32-layer-bank-create!
      prog drv specs
      cutoff: cutoff
      cumulative-cutoff?: cum-cut?
      value-margin: val-margin
      sink-blocks: sink-blks
      local-blocks: local-blks)))

(def +super32-sync-tape-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (%ensure-super32-sync-tape! (b : super32-layer-bank) (dcnt : :fixnum)) => :u8vector
  (let* ((need (fx* (fxmax 1 dcnt) +dev-disp-bytes+))
         (cur  (concurrent-table-ref +super32-sync-tape-cache+ b #f)))
    (if (and (u8vector? cur) (fx>= (u8vector-length cur) need))
      cur
      (let ((nv (make-u8vector need 0)))
        (concurrent-table-set! +super32-sync-tape-cache+ b nv)
        nv))))

(def (super32-layer-bank-free! (bank : super32-layer-bank)) => :void
  (using (b bank :- super32-layer-bank)
    (unless b.freed?
      (set! b.freed? #t)
      (concurrent-table-delete! +super32-sync-tape-cache+ b)
      (let ((n (vector-length b.layers)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let ((slot (vector-ref b.layers i)))
            (when (super32-layer-slot? slot)
              (using (s slot :- super32-layer-slot)
                (when (fx>= s.kmin-bid 0) (gpu-prog-free-buf! b.prog s.kmin-bid))
                (when (fx>= s.kmax-bid 0) (gpu-prog-free-buf! b.prog s.kmax-bid)))))))))
  (void))

;; ============================================================================
;; 3. Per-Layer Envelope Synchronization (O(1) Incremental vs Full vs SWA-Wrap)
;; ============================================================================

(def (%layer-bufs (s : super32-layer-slot) (stats-bid : :fixnum))
  `((0 ,(%h-dev s.q-bid))
    (1 ,(%h-dev s.k-bid))
    (2 ,(%h-dev s.v-bid))
    (3 ,(%h-dev s.kmin-bid))
    (4 ,(%h-dev s.kmax-bid))
    (5 ,(%h-dev s.o-bid))
    (6 ,(%h-dev stats-bid))))

(def (%layer-pack-imms (s : super32-layer-slot) (seq-len : :fixnum) (n-blocks : :fixnum)
                       (cutoff-u32 : :integer) (start-blk : :fixnum)
                       (sink-blks : :fixnum) (local-blks : :fixnum))
  (let* ((cap-blks (fxquotient (fx+ s.kv-cap 31) 32))
         (pack     (fxior (fxarithmetic-shift-left (fxand sink-blks #xFFFF) 16)
                          (fxand local-blks #xFFFF)))
         (meta     (u32s->u8v-le (list (bitwise-and s.kv-cap #xFFFFFFFF)
                                       (bitwise-and cap-blks #xFFFFFFFF)
                                       (bitwise-and start-blk #xFFFFFFFF)
                                       (bitwise-and pack #xFFFFFFFF)))))
    `((7  ,(%u32-le s.h-q))
      (8  ,(%u32-le s.h-kv))
      (9  ,(%u32-le seq-len))
      (10 ,(%u32-le s.head-dim))
      (11 ,(%u32-le n-blocks))
      (12 ,(%u32-le s.scale-u32))
      (13 ,(%u32-le cutoff-u32))
      (14 ,meta))))

(def (%layer-f16-env-bufs (s : super32-layer-slot))
  `((0 ,(%h-dev s.k-bid))
    (1 ,(%h-dev s.kmin-bid))
    (2 ,(%h-dev s.kmax-bid))))

(def (%layer-f16-env-imms (s : super32-layer-slot) (seq-len : :fixnum) (n-blocks : :fixnum)
                          (start-blk : :fixnum) (sink-blks : :fixnum) (local-blks : :fixnum))
  (let* ((cap-blks (fxquotient (fx+ s.kv-cap 31) 32))
         (pack     (fxior (fxarithmetic-shift-left (fxand sink-blks #xFFFF) 16)
                          (fxand local-blks #xFFFF))))
    `((3 ,(u32s->u8v-le (list (bitwise-and s.h-q #xFFFFFFFF)
                             (bitwise-and s.h-kv #xFFFFFFFF)
                             (bitwise-and seq-len #xFFFFFFFF)
                             (bitwise-and s.head-dim #xFFFFFFFF))))
      (4 ,(u32s->u8v-le (list (bitwise-and n-blocks #xFFFFFFFF)
                             (bitwise-and cap-blks #xFFFFFFFF)
                             (bitwise-and start-blk #xFFFFFFFF)
                             (bitwise-and pack #xFFFFFFFF)))))))

(def (%layer-f16-attn-bufs (s : super32-layer-slot) (stats-bid : :fixnum))
  `((0 ,(%h-dev s.q-bid))
    (1 ,(%h-dev s.k-bid))
    (2 ,(%h-dev s.v-bid))
    (3 ,(%h-dev s.o-bid))
    (4 ,(%h-dev s.kmin-bid))
    (5 ,(%h-dev s.kmax-bid))
    (6 ,(%h-dev stats-bid))))

(def (%layer-f16-attn-imms (s : super32-layer-slot) (seq-len : :fixnum) (n-blocks : :fixnum)
                           (cutoff-u32 : :integer) (sink-blks : :fixnum) (local-blks : :fixnum))
  (let* ((cap-blks (fxquotient (fx+ s.kv-cap 31) 32))
         (pack     (fxior (fxarithmetic-shift-left (fxand sink-blks #xFFFF) 16)
                          (fxand local-blks #xFFFF))))
    `((7 ,(u32s->u8v-le (list (bitwise-and s.h-q #xFFFFFFFF)
                             (bitwise-and s.h-kv #xFFFFFFFF)
                             (bitwise-and seq-len #xFFFFFFFF)
                             (bitwise-and s.head-dim #xFFFFFFFF))))
      (8 ,(u32s->u8v-le (list (bitwise-and n-blocks #xFFFFFFFF)
                             (bitwise-and cap-blks #xFFFFFFFF)
                             (bitwise-and s.gated-q #xFFFFFFFF)
                             (bitwise-and pack #xFFFFFFFF))))
      (9 ,(u32s->u8v-le (list (bitwise-and s.scale-u32 #xFFFFFFFF)
                             (bitwise-and cutoff-u32 #xFFFFFFFF)))))))

;; Synchronize a single layer's Super32 envelopes at `seq-len`.
;; Returns `(values action ok?)` where `action` is:
;;   `'swa-wrapped` (fail-closed, zero GPU rebuild, zero stale skip),
;;   `'fresh`       (already exact for current epochs & `seq-len`),
;;   `'incremental` (O(1) tail-block update `[floor(max(0, indexed-1)/32) .. ceil(seq-len/32))`), or
;;   `'full`        (full `[0 .. ceil(seq-len/32))` rebuild).
(def (super32-layer-bank-sync-layer!
       (bank : super32-layer-bank)
       (layer-idx : :fixnum)
       (seq-len : :fixnum))
  (using (b bank :- super32-layer-bank)
    (let* ((slot    (:- (vector-ref b.layers layer-idx) super32-layer-slot))
           (drv     (:- b.driver device-gqa-super32-driver))
           (cur-ep  (gpu-prog-emuu-kv-write-epoch b.prog))
           (cur-cep (gpu-prog-emuu-kv-compaction-epoch b.prog)))
      (using ((s slot :- super32-layer-slot)
              (d drv  :- device-gqa-super32-driver))
        (let ((dispatch-env!
                (lambda (n-blocks start-blk cnt)
                  (let ((tape (make-u8vector +dev-disp-bytes+ 0)))
                    (if (eq? s.kv-dtype 'f16)
                      (%pack-tg! tape 0 d.p-f16-env cnt s.h-kv 128
                                 (%layer-f16-env-bufs s)
                                 (%layer-f16-env-imms s seq-len n-blocks start-blk b.sink-blocks b.local-blocks))
                      (%pack-tg! tape 0 d.p-env-strided cnt s.h-kv 128
                                 (%layer-bufs s d.stats-buf-id)
                                 (%layer-pack-imms s seq-len n-blocks
                                                   (f32->u32-bits (super32-layer-bank-effective-cutoff b seq-len))
                                                   start-blk b.sink-blocks b.local-blocks)))
                    (%submit-and-wait! b.prog tape 1)))))
          (cond
            ((not (super32-layer-linear-unwrapped? seq-len s.kv-cap s.swa-window))
             (set! s.swa-wrap-skips (fx+ s.swa-wrap-skips 1))
             (values 'swa-wrapped #t))
            ((and (fx= s.bounds-epoch cur-ep)
                  (fx= s.bounds-compaction-epoch cur-cep)
                  (fx= s.indexed-n-kv seq-len))
             (values 'fresh #t))
            ((super32-layer-incremental-admit? s cur-cep seq-len)
             (let* ((n-blocks  (fxquotient (fx+ seq-len 31) 32))
                    (start-blk (fxarithmetic-shift-right (fxmax 0 (fx- s.indexed-n-kv 1)) 5))
                    (dirty-cnt (fx- n-blocks start-blk))
                    (ok?       (dispatch-env! n-blocks start-blk dirty-cnt)))
               (when ok?
                 (set! s.bounds-epoch cur-ep)
                 (set! s.indexed-n-kv seq-len)
                 (set! s.incremental-rebuilds (fx+ s.incremental-rebuilds 1))
                 (set! s.blocks-rebuilt (fx+ s.blocks-rebuilt (fx* dirty-cnt s.h-kv))))
               (values 'incremental ok?)))
            (else
             (let* ((n-blocks (fxquotient (fx+ seq-len 31) 32))
                    (ok?      (dispatch-env! n-blocks 0 n-blocks)))
               (when ok?
                 (set! s.bounds-epoch cur-ep)
                 (set! s.bounds-compaction-epoch cur-cep)
                 (set! s.indexed-n-kv seq-len)
                 (set! s.full-rebuilds (fx+ s.full-rebuilds 1))
                 (set! s.blocks-rebuilt (fx+ s.blocks-rebuilt (fx* n-blocks s.h-kv))))
               (values 'full ok?)))))))))

;; Pure O(L) CPU predicate: true iff at least one layer in `bank` is linear unwrapped at `seq-len`.
(def (super32-layer-bank-has-admissible-layer?
       (bank : super32-layer-bank)
       (seq-len : :fixnum)) => :boolean
  (using (b bank :- super32-layer-bank)
    (let ((n (vector-length b.layers)))
      (let lp ((i 0))
        (cond
          ((fx>= i n) #f)
          ((let ((s (:- (vector-ref b.layers i) super32-layer-slot)))
             (super32-layer-linear-unwrapped? seq-len (super32-layer-slot-kv-cap s) (super32-layer-slot-swa-window s)))
           #t)
          (else (lp (fx+ i 1))))))))

;; Pack all dirty per-layer `[K_min, K_max]` envelope dispatches into a reusable
;; per-bank tape. Every layer writes disjoint device buffers, so `MTLDispatchTypeConcurrent`
;; eliminates `dcnt - 1` GPU pipeline barriers when `allow-conc?` is active.
(def (super32-layer-bank-pack-sync-tape!
       (bank : super32-layer-bank) (seq-len : :fixnum) (dirty-rev : :list)
       (allow-conc? : :boolean := #t))
  (using (b bank :- super32-layer-bank)
    (let* ((drv     (:- b.driver device-gqa-super32-driver))
           (cut-u32 (f32->u32-bits (super32-layer-bank-effective-cutoff b seq-len)))
           (dcnt    (length dirty-rev))
           (tape    (%ensure-super32-sync-tape! b dcnt))
           (conc?   (and allow-conc?
                         (wavefront-inram-concurrent-dag-enabled?)
                         (fx>= dcnt 2))))
      (using (d drv :- device-gqa-super32-driver)
        (let pack-lp ((ds dirty-rev) (ci 0))
          (when (pair? ds)
            (let* ((item      (car ds))
                   (s         (:- (vector-ref item 0) super32-layer-slot))
                   (n-blocks  (:- (vector-ref item 2) :fixnum))
                   (start-blk (:- (vector-ref item 3) :fixnum))
                   (cnt       (:- (vector-ref item 4) :fixnum)))
              (if (eq? (super32-layer-slot-kv-dtype s) 'f16)
                (%pack-tg! tape ci d.p-f16-env cnt (super32-layer-slot-h-kv s) 128
                           (%layer-f16-env-bufs s)
                           (%layer-f16-env-imms s seq-len n-blocks start-blk b.sink-blocks b.local-blocks))
                (%pack-tg! tape ci d.p-env-strided cnt (super32-layer-slot-h-kv s) 128
                           (%layer-bufs s d.stats-buf-id)
                           (%layer-pack-imms s seq-len n-blocks cut-u32 start-blk b.sink-blocks b.local-blocks)))
              (when conc? (tape-record-set-concurrent! tape ci #t))
              (pack-lp (cdr ds) (fx+ ci 1))))))
      (values tape dcnt conc? (if conc? (fxmax 0 (fx- dcnt 1)) 0)))))

;; Synchronize every layer in the bank independently at `seq-len` using AT MOST ONE
;; barrier-free concurrent Metal CB (`Lean Theorem 41`: eliminates `O(L)` per-layer CB waits!).
;; Returns an alist of `(layer-idx . action)`.
(def (super32-layer-bank-sync-all! (bank : super32-layer-bank) (seq-len : :fixnum)) => :list
  (using (b bank :- super32-layer-bank)
    (set! b.active-seq-len seq-len)
    (let* ((n       (vector-length b.layers))
           (cur-ep  (gpu-prog-emuu-kv-write-epoch b.prog))
           (cur-cep (gpu-prog-emuu-kv-compaction-epoch b.prog)))
      ;; Pass 1 (pure CPU): classify all layers and collect dirty GPU envelope dispatches
      (let lp ((i 0) (acts '()) (dirty '()))
        (if (fx>= i n)
          (let ((dirty-rev (reverse dirty))
                (acts-rev  (reverse acts)))
            ;; Pass 2: submit ALL dirty layers in ONE SINGLE concurrent Metal command buffer!
            (when (pair? dirty-rev)
              (let-values (((tape dcnt _conc? _bsav)
                            (super32-layer-bank-pack-sync-tape! bank seq-len dirty-rev #t)))
                (unless (%submit-and-wait! b.prog tape dcnt)
                  (error "super32-layer-bank-sync-all!: batched GPU envelope sync failed" dcnt seq-len)))
              ;; Atomically commit epoch/stats for every synced layer
              (for-each
                (lambda (item)
                  (using (s (vector-ref item 0) :- super32-layer-slot)
                    (let ((kind (vector-ref item 1))
                          (cnt  (:- (vector-ref item 4) :fixnum)))
                      (set! s.bounds-epoch cur-ep)
                      (set! s.indexed-n-kv seq-len)
                      (set! s.blocks-rebuilt (fx+ s.blocks-rebuilt (fx* cnt s.h-kv)))
                      (if (eq? kind 'incremental)
                        (set! s.incremental-rebuilds (fx+ s.incremental-rebuilds 1))
                        (begin
                          (set! s.bounds-compaction-epoch cur-cep)
                          (set! s.full-rebuilds (fx+ s.full-rebuilds 1)))))))
                dirty-rev))
            acts-rev)
          (using (s (vector-ref b.layers i) :- super32-layer-slot)
            (cond
              ((not (super32-layer-linear-unwrapped? seq-len s.kv-cap s.swa-window))
               (set! s.swa-wrap-skips (fx+ s.swa-wrap-skips 1))
               (lp (fx+ i 1) (cons (cons i 'swa-wrapped) acts) dirty))
              ((and (fx= s.bounds-epoch cur-ep)
                    (fx= s.bounds-compaction-epoch cur-cep)
                    (fx= s.indexed-n-kv seq-len))
               (lp (fx+ i 1) (cons (cons i 'fresh) acts) dirty))
              ((super32-layer-incremental-admit? s cur-cep seq-len)
               (let* ((n-blocks  (fxquotient (fx+ seq-len 31) 32))
                      (start-blk (fxarithmetic-shift-right (fxmax 0 (fx- s.indexed-n-kv 1)) 5))
                      (dirty-cnt (fx- n-blocks start-blk)))
                 (lp (fx+ i 1) (cons (cons i 'incremental) acts)
                     (cons (vector s 'incremental n-blocks start-blk dirty-cnt) dirty))))
              (else
               (let ((n-blocks (fxquotient (fx+ seq-len 31) 32)))
                 (lp (fx+ i 1) (cons (cons i 'full) acts)
                     (cons (vector s 'full n-blocks 0 n-blocks) dirty)))))))))))

;; Composable speculative-decode wave coordinator (Lean 4 Theorems 39 & 41):
;;   - When `batch > 1` (speculative verify wave): leaves all per-layer envelopes
;;     untouched, increments `spec-verify-bypasses`, and returns `((wave-mode . spec-verify-bypass) ...)`.
;;     The installed op-rewriter sees `batch > 1` and transparently falls through to native exact GQA.
;;   - When `batch == 1` (single-token decode wave): synchronizes all unwrapped layers in AT MOST
;;     ONE batched Metal CB, and invalidates cached graph tapes ONLY when at least one unwrapped
;;     layer is active (zero tape invalidation when all layers are SWA-wrapped!).
(def (super32-layer-bank-prepare-wave!
       (bank : super32-layer-bank)
       (seq-len : :fixnum)
       (batch : :fixnum)
       tenc: (tenc-opt #f)) => :list
  (using (b bank :- super32-layer-bank)
    (if (fx> batch 1)
      (begin
        (set! b.spec-verify-bypasses (fx+ b.spec-verify-bypasses 1))
        `((wave-mode . spec-verify-bypass)
          (batch . ,batch)
          (seq-len . ,seq-len)))
      (let* ((prev-seq   b.active-seq-len)
             (actions    (super32-layer-bank-sync-all! bank seq-len))
             (has-act?   (let lp ((as actions))
                           (and (pair? as)
                                (or (not (eq? (cdar as) 'swa-wrapped))
                                    (lp (cdr as))))))
             (rebuilt?   (let lp ((as actions))
                           (and (pair? as)
                                (or (eq? (cdar as) 'incremental)
                                    (eq? (cdar as) 'full)
                                    (lp (cdr as))))))
             (dirty?     (and has-act? (or rebuilt? (not (fx= prev-seq seq-len))))))
        ;; Selective B=1 eviction preserves 100% of cached B>=2 concurrent-DAG speculative tapes
        ;; (`Q6kContiguousBurstZeroModGqaAndB1TapeIsolationLaw.lean` Section 3).
        (when (and dirty? (graph-tape-encoder? tenc-opt))
          (graph-tape-invalidate-b1-tapes! (:- tenc-opt graph-tape-encoder)))
        `((wave-mode . decode-super32-synced)
          (batch . ,batch)
          (seq-len . ,seq-len)
          (tape-invalidated? . ,dirty?)
          (effective-cutoff . ,(super32-layer-bank-effective-cutoff bank seq-len))
          (layer-actions . ,actions))))))

;; Execute a single layer directly on GPU with strict SWA-wrap & epoch gates.
;; Returns `(values mode skipped eval ok?)`.
(def (super32-layer-bank-exec-layer!
       (bank : super32-layer-bank)
       (layer-idx : :fixnum)
       (seq-len : :fixnum)
       force-reference?: (force-ref? : :boolean := #f))
  (using (b bank :- super32-layer-bank)
    (let* ((slot     (:- (vector-ref b.layers layer-idx) super32-layer-slot))
           (drv      (:- b.driver device-gqa-super32-driver))
           (cur-ep   (gpu-prog-emuu-kv-write-epoch b.prog))
           (cur-cep  (gpu-prog-emuu-kv-compaction-epoch b.prog)))
      (using ((s slot :- super32-layer-slot)
              (d drv  :- device-gqa-super32-driver))
        (let* ((eff-len  (fxmin seq-len s.kv-cap))
               (n-blocks (fxquotient (fx+ eff-len 31) 32))
               (use-ann? (and (not force-ref?)
                              (super32-layer-rewrite-admit? s cur-ep cur-cep seq-len 1)))
               (cut-u32  (f32->u32-bits (super32-layer-bank-effective-cutoff b eff-len)))
               (tape     (make-u8vector +dev-disp-bytes+ 0)))
          (gpu-prog-write-u32! b.prog d.stats-buf-id 0 d.zero-u32 4)
          (if (eq? s.kv-dtype 'f16)
            (let-values (((pso tg-sz) (device-gqa-super32-f16-pso d s.head-dim)))
              (let ((eff-cut (if use-ann? cut-u32 (f32->u32-bits 1.0e30))))
                (%pack-tg! tape 0 pso s.h-q 1 tg-sz
                           (%layer-f16-attn-bufs s d.stats-buf-id)
                           (%layer-f16-attn-imms s eff-len n-blocks eff-cut b.sink-blocks b.local-blocks))))
            (let ((pso  (if use-ann? d.p-ann-strided d.p-ref-strided))
                  (bufs (%layer-bufs s d.stats-buf-id))
                  (imms (%layer-pack-imms s eff-len n-blocks cut-u32 0 b.sink-blocks b.local-blocks)))
              (%pack-tg! tape 0 pso s.h-q 1 128 bufs imms)))
          (let ((ok? (%submit-and-wait! b.prog tape 1)))
            (if (not ok?)
              (values (if use-ann? 'super32-annihilation 'full-reference-fallback) 0 0 #f)
              (begin
                (gpu-prog-read-u32! b.prog d.stats-buf-id 0 d.stats-u32 2)
                (let ((sk (u32vector-ref d.stats-u32 0))
                      (ev (u32vector-ref d.stats-u32 1)))
                  (if use-ann?
                    (set! s.annihilated-waves (fx+ s.annihilated-waves 1))
                    (set! s.fallback-waves (fx+ s.fallback-waves 1)))
                  (set! s.total-blocks-skipped (fx+ s.total-blocks-skipped sk))
                  (set! s.total-blocks-eval (fx+ s.total-blocks-eval ev))
                  (values (if use-ann? 'super32-annihilation 'full-reference-fallback)
                          sk ev #t))))))))))

;; ============================================================================
;; 4. Composable `graph-tape-encoder` Op-Rewriter Integration
;; ============================================================================

;; Install a composable `op-rewriter` on `tenc` that intercepts `B == 1`
;; `+mg-op-gqa-attn+` ops for any admitted linear unwrapped fresh layer and emits
;; `kont_gqa_super_annihilation_attn_strided` directly into the 256B blind POD tape.
;; SWA-wrapped, stale, or `B > 1` layers return `0` and fall through to native exact GQA.
;; Returns the previous `op-rewriter` handle for deterministic restoration.
(def (super32-layer-bank-install-rewriter!
       (tenc : graph-tape-encoder)
       (bank : super32-layer-bank))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-fn (and prev (cdr prev))))
    (using (b bank :- super32-layer-bank)
      (let ((drv (:- b.driver device-gqa-super32-driver)))
        (using (d drv :- device-gqa-super32-driver)
          (graph-tape-set-op-rewriter!
            tenc
            (list 'super32-layer-bank (vector-length b.layers) (and prev (car prev)))
            (lambda (i op B emit-tg! rem)
              (let ((kind (u32vector-ref op 0)))
                (cond
                  ((fx= kind +mg-op-gqa-attn+)
                   (let ((slot (hash-get b.layers-by-op i)))
                     (if (not (super32-layer-slot? slot))
                       (if prev-fn (prev-fn i op B emit-tg! rem) 0)
                       (using (s slot :- super32-layer-slot)
                         (let* ((cur-ep  (gpu-prog-emuu-kv-write-epoch b.prog))
                                (cur-cep (gpu-prog-emuu-kv-compaction-epoch b.prog))
                                (seq-len b.active-seq-len)
                                (pl      (gpu-program-tmp-plan-u8 b.prog))
                                (is-tree (if (and (u8vector? pl) (fx>= (u8vector-length pl) 4))
                                           (fxior (u8vector-ref pl 0)
                                                  (fxarithmetic-shift-left (u8vector-ref pl 1) 8)
                                                  (fxarithmetic-shift-left (u8vector-ref pl 2) 16)
                                                  (fxarithmetic-shift-left (u8vector-ref pl 3) 24))
                                           0)))
                           (if (super32-layer-rewrite-admit? s cur-ep cur-cep seq-len B is-tree: is-tree)
                             (let* ((n-blocks (fxquotient (fx+ seq-len 31) 32))
                                    (cap-blks (fxquotient (fx+ s.kv-cap 31) 32))
                                    (cut-u32  (f32->u32-bits (super32-layer-bank-effective-cutoff b seq-len)))
                                    (pack     (fxior (fxarithmetic-shift-left (fxand b.sink-blocks #xFFFF) 16)
                                                     (fxand b.local-blocks #xFFFF))))
                               (if (eq? s.kv-dtype 'f16)
                                 (let-values (((pso tg-sz) (device-gqa-super32-f16-pso d s.head-dim)))
                                   (emit-tg!
                                     pso s.h-q 1 1 tg-sz 1 1
                                     (%layer-f16-attn-bufs s d.stats-buf-id)
                                     `((7 ,s.h-q ,s.h-kv ,seq-len ,s.head-dim)
                                       (8 ,n-blocks ,cap-blks ,s.gated-q ,pack)
                                       (9 ,s.scale-u32 ,cut-u32))))
                                 (emit-tg!
                                   d.p-ann-strided s.h-q 1 1 128 1 1
                                   (%layer-bufs s d.stats-buf-id)
                                   `((7  ,s.h-q)
                                     (8  ,s.h-kv)
                                     (9  ,seq-len)
                                     (10 ,s.head-dim)
                                     (11 ,n-blocks)
                                     (12 ,s.scale-u32)
                                     (13 ,cut-u32)
                                     (14 ,s.kv-cap ,cap-blks 0 ,pack))))
                               (set! s.rewritten-waves (fx+ s.rewritten-waves 1))
                               1)
                             (begin
                               (set! s.fallback-waves (fx+ s.fallback-waves 1))
                               (if prev-fn (prev-fn i op B emit-tg! rem) 0))))))))
                  (prev-fn (prev-fn i op B emit-tg! rem))
                  (else 0))))))))
    (graph-tape-invalidate-tapes! tenc)
    prev))

(def (super32-layer-bank-restore-rewriter! (tenc : graph-tape-encoder) prev) => :void
  (if prev
    (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
    (graph-tape-clear-op-rewriter! tenc))
  (graph-tape-invalidate-tapes! tenc)
  (void))

;; Scoped op-rewriter guard: installs `bank` on `tenc`, invokes `(thunk)`, and
;; deterministically restores the prior rewriter even if `thunk` raises.
(def (with-super32-graph-rewriter (tenc : graph-tape-encoder) (bank : super32-layer-bank) thunk)
  (let ((prev (super32-layer-bank-install-rewriter! tenc bank)))
    (try
      (thunk)
      (finally
        (super32-layer-bank-restore-rewriter! tenc prev)))))

(def (super32-layer-bank-stats (bank : super32-layer-bank)) => :list
  (using (b bank :- super32-layer-bank)
    (let ((n (vector-length b.layers)))
      (let lp ((i 0) (acc '()))
        (if (fx>= i n)
          (reverse acc)
          (using (s (vector-ref b.layers i) :- super32-layer-slot)
            (lp (fx+ i 1)
                (cons `((layer-idx            . ,s.layer-idx)
                        (op-idx               . ,s.op-idx)
                        (kv-dtype             . ,s.kv-dtype)
                        (head-dim             . ,s.head-dim)
                        (gated-q              . ,s.gated-q)
                        (kv-cap               . ,s.kv-cap)
                        (swa-window           . ,s.swa-window)
                        (indexed-n-kv         . ,s.indexed-n-kv)
                        (bounds-epoch         . ,s.bounds-epoch)
                        (bounds-compaction-ep . ,s.bounds-compaction-epoch)
                        (full-rebuilds        . ,s.full-rebuilds)
                        (incremental-rebuilds . ,s.incremental-rebuilds)
                        (blocks-rebuilt       . ,s.blocks-rebuilt)
                        (swa-wrap-skips       . ,s.swa-wrap-skips)
                        (annihilated-waves    . ,s.annihilated-waves)
                        (rewritten-waves      . ,s.rewritten-waves)
                        (fallback-waves       . ,s.fallback-waves)
                        (total-blocks-skipped . ,s.total-blocks-skipped)
                        (total-blocks-eval    . ,s.total-blocks-eval))
                      acc))))))))
