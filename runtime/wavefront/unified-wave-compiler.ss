;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Single-Authority Unified Wave Compiler, Dyadic Parametric Tape Engine,
;;; Full-Capacity Prefill Planner & Shared Encoder Authority
;;; (`runtime/wavefront/unified-wave-compiler.ss`).
;;;
;;; Mounted under Yuanxu Feature `(decode +unified-wave-compiler)`.
;;; Pure Gerbil Scheme built on native Gerbil Actor and `:std/sync`
;;; (`atomic`, `mutex-guard`), with zero C/FFI, strict sealed types, and strict
;;; `RUNTIME_IMPORTS_SERVER = 0`.
;;;
;;; Grounded directly in:
;;;   - SysML v2: `KontinuumDelcUnifiedWaveCompiler` (`REQ-DELC-51`)
;;;   - Lean 4:   `dev/proofs/lean/UnifiedWaveCompilerSafety.lean`
;;;   - Quint:    `dev/proofs/quint/unified_wave_compiler_spec.qnt`

(import :std/sync/atomic
        (only-in :tao3k/kontinuum/std/ops/completion-gate make-completion-fifo-gate with-completion-fifo-gate)
        (only-in :clan/poo/object .cc .def .@)
        (only-in :clan/poo/type define-type Record Bool Symbol Exactly)
        (only-in :clan/poo/number Integer)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le! u8-ref-u32-le u8vector-copy))

(export
  ;; Hardware & patch constants
  +uwc-max-hardware-batch+
  +uwc-dyadic-class-count+
  +uwc-dyadic-classes+
  +uwc-patch-pos+
  +uwc-patch-pos-plus-one+
  +uwc-patch-batch-mul+
  +uwc-patch-batch-ceil-div+
  +uwc-patch-batch-align+
  ;; 1. Dyadic batch-equivalence lattice & alignment algebra
  dyadic-batch-class
  dyadic-class?
  dyadic-class-index
  dyadic-class-lower
  uwc-ceil-div
  uwc-align-up
  ;; 2. Full-capacity prefill chunk planner
  plan-prefill-chunks
  prefill-wave-count
  ;; 3. Hoisted dispatch-policy snapshot (zero POO lookups per op)
  (struct-out dispatch-policy-snapshot)
  snapshot-dispatch-policy
  policy-snapshot-dyadic-compatible?
  ;; 4. Parametric tape patch-site recorder & flat in-place patcher
  (struct-out tape-patch-collector)
  create-tape-patch-collector
  tape-patch-collector-reset!
  tape-patch-record-pos!
  tape-patch-record-pos-plus-one!
  tape-patch-record-batch-mul!
  tape-patch-record-batch-ceil-div!
  tape-patch-record-batch-align!
  tape-patch-collector-mark-non-dyadic!
  tape-patch-collector-freeze
  (struct-out compiled-tape-template)
  make-compiled-tape-template
  apply-tape-pos-patches!
  apply-tape-batch-patches!
  apply-tape-template-patches!
  clone-raw-tape-u8-rebind-handles
  build-slot-rebind-pairs
  clone-compiled-tape-template-rebind-handles
  ;; 5. Single-authority wait-free shared encoder cell
  (struct-out shared-encoder-cell)
  create-shared-encoder-cell
  shared-encoder-cell-closed?
  shared-encoder-cell-bound?
  shared-encoder-cell-get-or-bind!
  shared-encoder-cell-ref
  shared-encoder-cell-record-compile!
  shared-encoder-cell-invalidate-policy!
  shared-encoder-cell-invalidate-library!
  shared-encoder-cell-close!
  shared-encoder-cell-telemetry
  ;; 6. Sealed POO contract & coordinator prototype
  DecodeUnifiedWaveCompilerContract
  UnifiedWaveCompilerCoordinator.
  unified-wave-compiler-summary)

;; -------------------------------------------------------------------------
;; Constants
;; -------------------------------------------------------------------------

(def +uwc-max-hardware-batch+   64)
(def +uwc-dyadic-class-count+   7)
(def +uwc-dyadic-classes+       '(1 2 4 8 16 32 64))

(def +uwc-patch-pos+            0)
(def +uwc-patch-pos-plus-one+   1)
(def +uwc-patch-batch-mul+      2)
(def +uwc-patch-batch-ceil-div+ 3)
(def +uwc-patch-batch-align+    4)

;; -------------------------------------------------------------------------
;; 1. Dyadic Batch-Equivalence Lattice & Exact Integer Algebra
;; -------------------------------------------------------------------------

(def (uwc-ceil-div (a : :fixnum) (b : :fixnum)) => :fixnum
  (if (or (fx<= a 0) (fx<= b 0))
    0
    (fxquotient (fx+ a (fx- b 1)) b)))

(def (uwc-align-up (x : :fixnum) (grain : :fixnum)) => :fixnum
  (if (fx<= grain 0)
    x
    (fx* (fxquotient (fx+ x (fx- grain 1)) grain) grain)))

(def (dyadic-batch-class (batch : :fixnum)) => :fixnum
  (cond
    ((fx<= batch 1)  1)
    ((fx<= batch 2)  2)
    ((fx<= batch 4)  4)
    ((fx<= batch 8)  8)
    ((fx<= batch 16) 16)
    ((fx<= batch 32) 32)
    (else            64)))

(def (dyadic-class? (c : :fixnum)) => :boolean
  (or (fx= c 1) (fx= c 2) (fx= c 4) (fx= c 8)
      (fx= c 16) (fx= c 32) (fx= c 64)))

(def (dyadic-class-index (c : :fixnum)) => :fixnum
  (cond
    ((fx<= c 1)  0)
    ((fx<= c 2)  1)
    ((fx<= c 4)  2)
    ((fx<= c 8)  3)
    ((fx<= c 16) 4)
    ((fx<= c 32) 5)
    (else        6)))

(def (dyadic-class-lower (c : :fixnum)) => :fixnum
  (cond
    ((fx<= c 1)  1)
    ((fx<= c 2)  2)
    ((fx<= c 4)  3)
    ((fx<= c 8)  5)
    ((fx<= c 16) 9)
    ((fx<= c 32) 17)
    (else        33)))

;; -------------------------------------------------------------------------
;; 2. Full-Capacity Prefill Chunk Planner (`cap = 64` default)
;; -------------------------------------------------------------------------

(def (plan-prefill-chunks (remaining : :fixnum)
                          (chunk-cap : :fixnum := +uwc-max-hardware-batch+)) => :list
  (let ((cap (fxmax 1 (fxmin +uwc-max-hardware-batch+ chunk-cap))))
    (if (fx<= remaining 0)
      '()
      (let lp ((rem remaining) (acc '()))
        (if (fx<= rem 0)
          (reverse acc)
          (let ((take (if (fx<= rem cap) rem cap)))
            (lp (fx- rem take) (cons take acc))))))))

(def (prefill-wave-count (remaining : :fixnum)
                         (chunk-cap : :fixnum := +uwc-max-hardware-batch+)) => :fixnum
  (if (fx<= remaining 0)
    0
    (let ((cap (fxmax 1 (fxmin +uwc-max-hardware-batch+ chunk-cap))))
      (uwc-ceil-div remaining cap))))

;; -------------------------------------------------------------------------
;; 3. Hoisted Dispatch-Policy Snapshot (Zero POO Lookups Inside Op Loop)
;; -------------------------------------------------------------------------

(defstruct dispatch-policy-snapshot
  ((mv4-max             : :fixnum)
   (mv8-max             : :fixnum)
   (wide-batch-mode     : :symbol)
   (lm-wide-mode        : :symbol)
   (lm-q6k-nr2?         : :boolean)
   (use-spec-quant?     : :boolean)
   (use-sxhalf?         : :boolean)
   (lm-spec-max-batch   : :fixnum)
   (enable-shortlist?   : :boolean)
   (enable-tape-cache?  : :boolean)
   (amx-bm16-max-n      : :fixnum)
   (lm-amx-bm16-max-b   : :fixnum)
   (gdn-readonly-max-b  : :fixnum)
   (gdn-wide-tg-dk      : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#dispatch-policy-snapshot)

(def (snapshot-dispatch-policy pol) => dispatch-policy-snapshot
  (make-dispatch-policy-snapshot
    (:- (.@ pol mv4-max-batch) :fixnum)
    (:- (.@ pol mv8-max-batch) :fixnum)
    (:- (.@ pol wide-batch-mode) :symbol)
    (:- (.@ pol lm-wide-mode) :symbol)
    (and (.@ pol lm-q6k-nr2?) #t)
    (and (.@ pol use-spec-quant-tiles?) #t)
    (and (.@ pol use-sxhalf-tiles?) #t)
    (:- (.@ pol lm-spec-max-batch) :fixnum)
    (and (.@ pol enable-shortlist-lm?) #t)
    (and (.@ pol enable-tape-cache?) #t)
    (:- (.@ pol amx-bm16-max-n) :fixnum)
    (:- (.@ pol lm-amx-bm16-max-b) :fixnum)
    (:- (.@ pol gdn-readonly-max-b) :fixnum)
    (:- (.@ pol gdn-wide-tg-dk) :fixnum)))

(def (%dyadic-or-zero? (v : :fixnum)) => :boolean
  (or (fx= v 0) (dyadic-class? v)))

(def (policy-snapshot-dyadic-compatible? (snap : dispatch-policy-snapshot)) => :boolean
  (using (s snap :- dispatch-policy-snapshot)
    (and (%dyadic-or-zero? s.mv4-max)
         (%dyadic-or-zero? s.mv8-max)
         (%dyadic-or-zero? s.lm-spec-max-batch)
         (%dyadic-or-zero? s.lm-amx-bm16-max-b)
         (%dyadic-or-zero? s.gdn-readonly-max-b))))

;; -------------------------------------------------------------------------
;; 4. Parametric Tape Patch-Site Recorder & Flat In-Place U8 Patcher
;; -------------------------------------------------------------------------

(defstruct tape-patch-collector
  (pos0-rev        ;; reverse list of byte offsets storing `pos0`
   pos0p1-rev      ;; reverse list of byte offsets storing `pos0 + 1`
   batch-rev       ;; reverse list of `(off kind arg1 arg2)`
   (non-dyadic? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#tape-patch-collector)

(def (create-tape-patch-collector) => tape-patch-collector
  (make-tape-patch-collector '() '() '() #f))

(def (tape-patch-collector-reset! (col : tape-patch-collector)) => :void
  (using (c col :- tape-patch-collector)
    (set! c.pos0-rev '())
    (set! c.pos0p1-rev '())
    (set! c.batch-rev '())
    (set! c.non-dyadic? #f))
  (void))

(def (tape-patch-record-pos! (col : tape-patch-collector) (byte-off : :fixnum)) => :void
  (using (c col :- tape-patch-collector)
    (set! c.pos0-rev (cons byte-off c.pos0-rev)))
  (void))

(def (tape-patch-record-pos-plus-one! (col : tape-patch-collector) (byte-off : :fixnum)) => :void
  (using (c col :- tape-patch-collector)
    (set! c.pos0p1-rev (cons byte-off c.pos0p1-rev)))
  (void))

(def (tape-patch-record-batch-mul! (col : tape-patch-collector)
                                   (byte-off : :fixnum)
                                   (mult : :fixnum)) => :void
  (using (c col :- tape-patch-collector)
    (set! c.batch-rev (cons (vector byte-off +uwc-patch-batch-mul+ mult 0) c.batch-rev)))
  (void))

(def (tape-patch-record-batch-ceil-div! (col : tape-patch-collector)
                                        (byte-off : :fixnum)
                                        (mult : :fixnum)
                                        (divisor : :fixnum)) => :void
  (using (c col :- tape-patch-collector)
    (set! c.batch-rev
          (cons (vector byte-off +uwc-patch-batch-ceil-div+ mult (fxmax 1 divisor)) c.batch-rev)))
  (void))

(def (tape-patch-record-batch-align! (col : tape-patch-collector)
                                     (byte-off : :fixnum)
                                     (stride : :fixnum)
                                     (grain : :fixnum)) => :void
  (using (c col :- tape-patch-collector)
    (set! c.batch-rev
          (cons (vector byte-off +uwc-patch-batch-align+ stride (fxmax 1 grain)) c.batch-rev)))
  (void))

(def (tape-patch-collector-mark-non-dyadic! (col : tape-patch-collector)) => :void
  (using (c col :- tape-patch-collector)
    (set! c.non-dyadic? #t))
  (void))

;; Flat packed `u32vector` representations for zero-alloc hot-path patching.
(def (tape-patch-collector-freeze (col : tape-patch-collector))
  (using (c col :- tape-patch-collector)
    (let* ((p0-lst (reverse c.pos0-rev))
           (p1-lst (reverse c.pos0p1-rev))
           (bt-lst (reverse c.batch-rev))
           (n0     (length p0-lst))
           (n1     (length p1-lst))
           (nb     (length bt-lst))
           (p0-vec (make-u32vector n0 0))
           (p1-vec (make-u32vector n1 0))
           (bt-vec (make-u32vector (fx* nb 4) 0)))
      (let lp ((xs p0-lst) (i 0))
        (when (pair? xs)
          (u32vector-set! p0-vec i (car xs))
          (lp (cdr xs) (fx+ i 1))))
      (let lp ((xs p1-lst) (i 0))
        (when (pair? xs)
          (u32vector-set! p1-vec i (car xs))
          (lp (cdr xs) (fx+ i 1))))
      (let lp ((xs bt-lst) (i 0))
        (when (pair? xs)
          (let ((e (car xs)) (j (fx* i 4)))
            (u32vector-set! bt-vec j         (vector-ref e 0))
            (u32vector-set! bt-vec (fx+ j 1) (vector-ref e 1))
            (u32vector-set! bt-vec (fx+ j 2) (vector-ref e 2))
            (u32vector-set! bt-vec (fx+ j 3) (vector-ref e 3)))
          (lp (cdr xs) (fx+ i 1))))
      (values p0-vec p1-vec bt-vec c.non-dyadic?))))

(defstruct compiled-tape-template
  ((tape-u8     : :u8vector)
   (n-dispatches : :fixnum)
   (pos0-offs   : :u32vector)
   (pos0p1-offs : :u32vector)
   (batch-quads : :u32vector)  ;; packed `[off kind arg1 arg2 ...]`
   (last-batch  : :fixnum)
   (end-E       : :fixnum)
   (end-k       : :fixnum)
   (end-tw-buf  : :fixnum)
   (end-gdn     : :fixnum)
   (end-lm-nb   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#compiled-tape-template)

(def (apply-tape-pos-patches! (u : :u8vector)
                              (pos0-offs : :u32vector)
                              (pos0p1-offs : :u32vector)
                              (pos0 : :fixnum)) => :void
  (let ((n0 (u32vector-length pos0-offs))
        (n1 (u32vector-length pos0p1-offs))
        (p1 (fx+ pos0 1)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n0))
      (u8-put-u32-le! u (u32vector-ref pos0-offs i) pos0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n1))
      (u8-put-u32-le! u (u32vector-ref pos0p1-offs i) p1)))
  (void))

(def (apply-tape-batch-patches! (u : :u8vector)
                                (batch-quads : :u32vector)
                                (batch : :fixnum)) => :void
  (let ((qlen (u32vector-length batch-quads)))
    (do ((j 0 (fx+ j 4))) ((fx>= j qlen))
      (let* ((off  (u32vector-ref batch-quads j))
             (kind (u32vector-ref batch-quads (fx+ j 1)))
             (a1   (u32vector-ref batch-quads (fx+ j 2)))
             (a2   (u32vector-ref batch-quads (fx+ j 3)))
             (val  (cond
                     ((fx= kind +uwc-patch-batch-mul+)
                      (fx* batch a1))
                     ((fx= kind +uwc-patch-batch-ceil-div+)
                      (uwc-ceil-div (fx* batch a1) a2))
                     ((fx= kind +uwc-patch-batch-align+)
                      (uwc-align-up (fx* batch a1) a2))
                     (else batch))))
        (u8-put-u32-le! u off val))))
  (void))

(def (apply-tape-template-patches! (tpl : compiled-tape-template)
                                   (pos0 : :fixnum)
                                   (batch : :fixnum)) => :void
  (using (t tpl :- compiled-tape-template)
    (apply-tape-pos-patches! t.tape-u8 t.pos0-offs t.pos0p1-offs pos0)
    (unless (fx= batch t.last-batch)
      (apply-tape-batch-patches! t.tape-u8 t.batch-quads batch)
      (set! t.last-batch batch)))
  (void))

;; Pure O(1)-per-dispatch bijective handle rebind over any raw 256B POD dispatch tape
;; (`FastCoalescerWideBk128AndIndCacheCloneLaw.lean` Section 3):
;; copies `src-u8` into a fresh `u8vector` and substitutes every matching buffer handle in
;; each record's `[44 .. 44 + 4*nbufs)` table (plus `indir-buf` at `+32` when `kind == 2`).
(def (clone-raw-tape-u8-rebind-handles
       (src-u8 : :u8vector) (n-dispatches : :fixnum) (swap-pairs : :list)) => :u8vector
  (let* ((u   (u8vector-copy src-u8))
         (lim (fxmin n-dispatches (fxquotient (u8vector-length u) 256))))
    (def (map-handle h)
      (let lp ((ps swap-pairs))
        (cond ((null? ps) #f)
              ((= h (caar ps)) (cdar ps))
              (else (lp (cdr ps))))))
    (when (pair? swap-pairs)
      (do ((r 0 (fx+ r 1))) ((fx>= r lim))
        (let* ((base  (fxarithmetic-shift-left r 8))
               (kind  (u8-ref-u32-le u base))
               (nbufs (fxmin 12 (u8vector-ref u (fx+ base 40)))))
          (do ((j 0 (fx+ j 1))) ((fx>= j nbufs))
            (let* ((off (fx+ base 44 (fxarithmetic-shift-left j 2)))
                   (nh  (map-handle (u8-ref-u32-le u off))))
              (when nh (u8-put-u32-le! u off nh))))
          (when (= kind 2)
            (let* ((ioff (fx+ base 32))
                   (nh   (map-handle (u8-ref-u32-le u ioff))))
              (when nh (u8-put-u32-le! u ioff nh)))))))
    u))

;; Build bijective non-colliding `(old-handle . new-handle)` swap pairs between
;; two equal-length runtime buffer ID lists (`h-fn` maps buffer ID -> 32-bit device handle).
;; Fails closed (`#f`) on mismatched missing IDs, conflicting mappings, or target aliasing.
(def (build-slot-rebind-pairs (old-rbs : :list) (new-rbs : :list) (h-fn : :procedure))
  (let lp ((os old-rbs) (ns new-rbs) (swaps '()))
    (cond
      ((and (null? os) (null? ns))
       (let ((ok? (let chk ((ps swaps))
                    (if (null? ps) #t
                      (let ((nh (cdar ps)))
                        (let inner ((xs old-rbs))
                          (cond
                            ((null? xs) (chk (cdr ps)))
                            ((and (fx>= (car xs) 0)
                                  (fx= (:- (h-fn (car xs)) :fixnum) nh)
                                  (not (assoc (:- (h-fn (car xs)) :fixnum) swaps)))
                             #f)
                            (else (inner (cdr xs))))))))))
         (and ok? (pair? swaps) swaps)))
      ((or (null? os) (null? ns)) #f)
      (else
       (let ((o (:- (car os) :fixnum)) (n (:- (car ns) :fixnum)))
         (cond
           ((and (fx< o 0) (fx< n 0)) (lp (cdr os) (cdr ns) swaps))
           ((or (fx< o 0) (fx< n 0)) #f)
           ((fx= o n) (lp (cdr os) (cdr ns) swaps))
           (else
            (let* ((oh (:- (h-fn o) :fixnum)) (nh (:- (h-fn n) :fixnum)) (ex (assoc oh swaps)))
              (cond
                ((and ex (fx= (cdr ex) nh)) (lp (cdr os) (cdr ns) swaps))
                (ex #f)
                (else (lp (cdr os) (cdr ns) (cons (cons oh nh) swaps))))))))))))

;; Pure O(1)-per-dispatch bijective handle rebind clone (`SAC-23`):
;; clones `tpl`'s 256B POD dispatch tape into a fresh `u8vector` (source template
;; stays 100% immutable), sharing immutable frozen patch-offset `u32vector`s identically.
(def (clone-compiled-tape-template-rebind-handles
       (tpl : compiled-tape-template) (swap-pairs : :list)) => compiled-tape-template
  (using (t tpl :- compiled-tape-template)
    (make-compiled-tape-template
      (clone-raw-tape-u8-rebind-handles t.tape-u8 t.n-dispatches swap-pairs)
      t.n-dispatches t.pos0-offs t.pos0p1-offs t.batch-quads
      t.last-batch t.end-E t.end-k t.end-tw-buf t.end-gdn t.end-lm-nb)))

;; -------------------------------------------------------------------------
;; 5. Single-Authority Wait-Free Shared Encoder Cell
;; -------------------------------------------------------------------------

(defstruct shared-encoder-cell
  ((name          : :symbol)
   (mu            : :t)       ;; mutex only for cold first-bind / invalidation
   (encoder-b     : :t)       ;; atomic-box holding single shared encoder or #f
   (closed-b      : :t)       ;; atomic-fxbox (0 = open, 1 = closed)
   (lib-rev-b     : :t)       ;; atomic-fxbox
   (tape-rev-b    : :t)       ;; atomic-fxbox
   (policy-rev-b  : :t)       ;; atomic-fxbox
   (classes-mask-b : :t)      ;; atomic-fxbox 7-bit mask of compiled dyadic classes
   (bind-hits-b   : :t)       ;; atomic-fxbox
   (bind-creates-b : :t))     ;; atomic-fxbox
  transparent: #t
  final: #t
  id: tao3k/kontinuum#shared-encoder-cell)

(def (create-shared-encoder-cell (name : :symbol := 'shared-wave-encoder)) => shared-encoder-cell
  (make-shared-encoder-cell
    name
    (make-completion-fifo-gate name)
    (make-atomic-box #f)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)
    (make-atomic-fxbox 0)))

(def (shared-encoder-cell-closed? (cell : shared-encoder-cell)) => :boolean
  (using (c cell :- shared-encoder-cell)
    (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))))

(def (shared-encoder-cell-ref (cell : shared-encoder-cell))
  (using (c cell :- shared-encoder-cell)
    (atomic-box-ref c.encoder-b (memory-order acquire))))

(def (shared-encoder-cell-bound? (cell : shared-encoder-cell)) => :boolean
  (and (shared-encoder-cell-ref cell) #t))

;; Wait-free acquire fast path after first bind; exact-once serialized creation on miss.
(def (shared-encoder-cell-get-or-bind! (cell : shared-encoder-cell) (create-thunk : :procedure))
  (using (c cell :- shared-encoder-cell)
    (if (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
      #f
      (let ((fast (atomic-box-ref c.encoder-b (memory-order acquire))))
        (if fast
          (begin
            (atomic-fxbox-fetch-add! c.bind-hits-b 1 (memory-order relaxed))
            fast)
          (with-completion-fifo-gate c.mu
            (if (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
              #f
              (let ((cur (atomic-box-ref c.encoder-b (memory-order acquire))))
                (if cur
                  (begin
                    (atomic-fxbox-fetch-add! c.bind-hits-b 1 (memory-order relaxed))
                    cur)
                  (let ((fresh (create-thunk)))
                    (when fresh
                      (atomic-box-set! c.encoder-b fresh (memory-order release))
                      (atomic-fxbox-fetch-add! c.bind-creates-b 1 (memory-order relaxed)))
                    fresh))))))))))

(def (%popcount-7 (mask : :fixnum)) => :fixnum
  (let lp ((i 0) (acc 0))
    (if (fx>= i +uwc-dyadic-class-count+)
      acc
      (lp (fx+ i 1)
          (if (fx= (fxand mask (fxarithmetic-shift-left 1 i)) 0) acc (fx+ acc 1))))))

(def (shared-encoder-cell-record-compile! (cell : shared-encoder-cell) (batch : :fixnum)) => :fixnum
  (using (c cell :- shared-encoder-cell)
    (if (or (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
            (not (atomic-box-ref c.encoder-b (memory-order acquire)))
            (fx<= batch 0)
            (fx> batch +uwc-max-hardware-batch+))
      (%popcount-7 (atomic-fxbox-ref c.classes-mask-b (memory-order acquire)))
      (let* ((bit (fxarithmetic-shift-left 1 (dyadic-class-index (dyadic-batch-class batch))))
             (cur (atomic-fxbox-ref c.classes-mask-b (memory-order acquire))))
        (if (not (fx= (fxand cur bit) 0))
          (%popcount-7 cur)
          (with-completion-fifo-gate c.mu
            (let* ((now  (atomic-fxbox-ref c.classes-mask-b (memory-order acquire)))
                   (next (fxior now bit)))
              (atomic-fxbox-set! c.classes-mask-b next (memory-order release))
              (%popcount-7 next))))))))

(def (shared-encoder-cell-invalidate-policy! (cell : shared-encoder-cell)) => :fixnum
  (using (c cell :- shared-encoder-cell)
    (if (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
      (atomic-fxbox-ref c.tape-rev-b (memory-order acquire))
      (with-completion-fifo-gate c.mu
        (if (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
          (atomic-fxbox-ref c.tape-rev-b (memory-order acquire))
          (begin
            (atomic-fxbox-fetch-add! c.policy-rev-b 1 (memory-order release))
            (atomic-fxbox-set! c.classes-mask-b 0 (memory-order release))
            (fx+ (atomic-fxbox-fetch-add! c.tape-rev-b 1 (memory-order release)) 1)))))))

(def (shared-encoder-cell-invalidate-library! (cell : shared-encoder-cell)) => :fixnum
  (using (c cell :- shared-encoder-cell)
    (if (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
      (atomic-fxbox-ref c.tape-rev-b (memory-order acquire))
      (with-completion-fifo-gate c.mu
        (if (not (fx= (atomic-fxbox-ref c.closed-b (memory-order acquire)) 0))
          (atomic-fxbox-ref c.tape-rev-b (memory-order acquire))
          (begin
            (atomic-fxbox-fetch-add! c.lib-rev-b 1 (memory-order release))
            (atomic-fxbox-set! c.classes-mask-b 0 (memory-order release))
            (fx+ (atomic-fxbox-fetch-add! c.tape-rev-b 1 (memory-order release)) 1)))))))

(def (shared-encoder-cell-close! (cell : shared-encoder-cell)) => :boolean
  (using (c cell :- shared-encoder-cell)
    (let ((first? (fx= (atomic-fxbox-swap! c.closed-b 1 (memory-order acquire-release)) 0)))
      (when first?
        (with-completion-fifo-gate c.mu
          (atomic-box-swap! c.encoder-b #f (memory-order acquire-release))
          (atomic-fxbox-set! c.classes-mask-b 0 (memory-order release))))
      first?)))

(def (shared-encoder-cell-telemetry (cell : shared-encoder-cell))
  (using (c cell :- shared-encoder-cell)
    (let ((mask (atomic-fxbox-ref c.classes-mask-b (memory-order acquire))))
      `((name             . ,c.name)
        (closed           . ,(shared-encoder-cell-closed? cell))
        (bound            . ,(shared-encoder-cell-bound? cell))
        (lib-rev          . ,(atomic-fxbox-ref c.lib-rev-b (memory-order acquire)))
        (tape-rev         . ,(atomic-fxbox-ref c.tape-rev-b (memory-order acquire)))
        (policy-rev       . ,(atomic-fxbox-ref c.policy-rev-b (memory-order acquire)))
        (compiled-classes . ,(%popcount-7 mask))
        (max-classes      . ,+uwc-dyadic-class-count+)
        (bind-hits        . ,(atomic-fxbox-ref c.bind-hits-b (memory-order acquire)))
        (bind-creates     . ,(atomic-fxbox-ref c.bind-creates-b (memory-order acquire)))))))

;; -------------------------------------------------------------------------
;; 6. Sealed POO Contract & Coordinator Prototype
;; -------------------------------------------------------------------------

(def DecodeUnifiedWaveCompilerContract
  (.cc (Record
         feature-name:                  [(Exactly 'unified-wave-compiler)]
         implementation-name:           [(Exactly 'single-authority-parametric-tape-compiler)]
         complexity-class:              [(Exactly 'O-const-parametric-tape-patch)]
         zero-ffi?:                     [(Exactly #t)]
         zero-ulp-exact?:               [(Exactly #t)]
         authority-module:              [(Exactly 'runtime/wavefront/unified-wave-compiler)]
         coordination-substrate:        [(Exactly 'native-gerbil-actor-std-sync)]
         max-hardware-batch:            [(Exactly 64)]
         max-dyadic-classes:            [(Exactly 7)]
         prefill-chunk-cap:             [(Exactly 64)]
         parametric-patch-bit-exact?:   [Bool]
         fused-inline-recur-snapshot?:  [Bool]
         single-shared-encoder?:        [Bool]
         hoisted-profile-physics?:      [Bool]
         direct-actuator-lowering?:     [Bool]
         runtime-imports-server:        [(Exactly 0)])
       identity: 'decode/unified-wave-compiler-contract
       sealed: #t))

(def (unified-wave-compiler-summary)
  `((authority . runtime/wavefront/unified-wave-compiler)
    (feature . unified-wave-compiler)
    (implementation . single-authority-parametric-tape-compiler)
    (substrate . native-gerbil-actor-std-sync)
    (max-hardware-batch . ,+uwc-max-hardware-batch+)
    (max-dyadic-classes . ,+uwc-dyadic-class-count+)
    (prefill-chunk-cap . ,+uwc-max-hardware-batch+)
    (parametric-patch-bit-exact? . #t)
    (fused-inline-recur-snapshot? . #t)
    (single-shared-encoder? . #t)
    (hoisted-profile-physics? . #t)
    (direct-actuator-lowering? . #t)
    (runtime-imports-server . 0)))

(.def UnifiedWaveCompilerCoordinator.
  feature-name:                  'unified-wave-compiler
  implementation-name:           'single-authority-parametric-tape-compiler
  complexity-class:              'O-const-parametric-tape-patch
  zero-ffi?:                     #t
  zero-ulp-exact?:               #t
  authority-module:              'runtime/wavefront/unified-wave-compiler
  coordination-substrate:        'native-gerbil-actor-std-sync
  max-hardware-batch:            64
  max-dyadic-classes:            7
  prefill-chunk-cap:             64
  parametric-patch-bit-exact?:   #t
  fused-inline-recur-snapshot?:  #t
  single-shared-encoder?:        #t
  hoisted-profile-physics?:      #t
  direct-actuator-lowering?:     #t
  runtime-imports-server:        0)
