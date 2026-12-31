;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Pure Tier-1 Concurrent GPU Dispatch-Tape DAG Scheduler & Barrier Compiler
;;; (`std/algorithms/concurrent-tape-dag.ss`).
;;;
;;; Grounded directly in Lean 4 (`ConcurrentTapeDagAndBlindActuatorLaw.lean`) and
;;; Quint (`concurrent_tape_dag_and_blind_actuator_spec.qnt`, 6/6 mutants caught):
;;;   - 100% of DAG hazard analysis (`RAW ∨ WAR ∨ WAW`), 3-value disjoint-region
;;;     algebra (`all | cold | hot`), topological island leveling, explicit barrier
;;;     insertion, and `pos0`/`pos0+1` byte-offset permutation bijection live in
;;;     pure Gerbil Scheme (`0` C/FFI, `0` runtime/kernel/server imports!).
;;;   - Supports caller-supplied multi-core parallel map (`ws-steal-pool` on Gambit
;;;     SMP) over independent fence-delimited layer DAG blocks (`0` shared locks).
;;;   - Blind hardware sidecars (`policy_bits == 0`) only replay `flags & 0x01`
;;;     (concurrent encoder) and `kind == 6` (`memoryBarrier`).

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :clan/poo/object .def)
        (only-in :tao3k/kontinuum/std/contracts/objects AlgorithmEngineBase.)
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 +gpu-dispatch-record-bytes+
                 +gpu-disp-barrier+
                 +gpu-flag-concurrent+
                 u8-ref-u32-le
                 pack-gpu-barrier-256b!
                 tape-record-set-concurrent!))

(export
  (struct-out dag-access)
  (struct-out dag-node)
  dag-region-overlap?
  dag-mutable-device-handle?
  dag-access-overlap?
  dag-access-list-overlap?
  dag-nodes-conflict?
  dag-extract-conservative-node
  dag-compute-levels
  dag-compute-alap-levels
  dag-compute-body-aligned-levels
  dag-remap-patch-byte-offset
  dag-remap-patch-u32vector
  dag-remap-patch-vector
  dag-remap-batch-quads
  dag-compile-concurrent-tape!
  dag-compile-concurrent-tape-with-patches!
  dag-concurrent-profitable?
  dag-tape-concurrent?
  dag-compile-adaptive-tape-with-patches!
  dag-fuse-concurrent-tapes-with-barrier!
  dag-fuse-adaptive-tapes!
  dag-compile-segmented-concurrent-tape!
  dag-compile-segmented-concurrent-template!
  dag-compile-concurrent-blocks-with-marks!
  dual-norm-merge-fusion-admissible?
  ConcurrentTapeDagCompiler.)

;; ============================================================================
;; 1. Lean-Bound Generalized Multi-Slice Disjoint-Region Hazard Algebra
;;    (`MultiSlicePatchDagAndActuatorCacheLaw.lean` — subsumes `all|cold|hot`
;;     AND arbitrary per-layer disjoint slice indices `0..L-1`)
;; ============================================================================

(defstruct dag-access
  ((buf-id : :fixnum)
   (region : :t))        ;; 'all | 'cold | 'hot | fixnum slice id (0, 1, ...)
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std#dag-access)

(defstruct dag-node
  ((reads      : :list)     ;; list of dag-access
   (writes     : :list)     ;; list of dag-access
   (hard-fence? : :boolean))
  transparent: #t
  final: #t
  id: tao3k/kontinuum/std#dag-node)

(def (dag-region-overlap? (r1 : :t) (r2 : :t)) => :boolean
  (or (eq? r1 'all) (eq? r2 'all) (eq? r1 r2)))

;; Mutable device buffer iff high 4-bit tag == 0 (not weight `0x10000000`)
;; and handle != dummy sentinel (`0x0FFFFFFF`).
(def (dag-mutable-device-handle? (h : :fixnum)) => :boolean
  (and (fx>= h 0)
       (fx= (fxand h #xF0000000) 0)
       (not (fx= h #x0FFFFFFF))))

(def (dag-access-overlap? (a : dag-access) (b : dag-access)) => :boolean
  (let ((ha (dag-access-buf-id a)))
    (and (dag-mutable-device-handle? ha)
         (fx= ha (dag-access-buf-id b))
         (dag-region-overlap? (dag-access-region a) (dag-access-region b)))))

(def (dag-access-list-overlap? (xs : :list) (ys : :list)) => :boolean
  (let lp-x ((rx xs))
    (if (null? rx)
      #f
      (let ((a (:- (car rx) dag-access)))
        (let lp-y ((ry ys))
          (cond
            ((null? ry) (lp-x (cdr rx)))
            ((dag-access-overlap? a (:- (car ry) dag-access)) #t)
            (else (lp-y (cdr ry)))))))))

;; Exact Coffman-Bernstein RAW ∨ WAR ∨ WAW (or hard fence) hazard relation.
(def (dag-nodes-conflict? (a : dag-node) (b : dag-node)) => :boolean
  (or (dag-node-hard-fence? a)
      (dag-node-hard-fence? b)
      (dag-access-list-overlap? (dag-node-writes a) (dag-node-reads b))
      (dag-access-list-overlap? (dag-node-reads a)  (dag-node-writes b))
      (dag-access-list-overlap? (dag-node-writes a) (dag-node-writes b))))

;; Fail-closed conservative extractor for any raw 256B `kont_gpu_dispatch_t` record:
;;   - Blits (`3`, `4`), `USE_WEIGHTS` (`5`), `BARRIER` (`6`) -> `hard-fence? = #t`
;;   - Compute dispatches (`0`, `1`, `2`) -> ALL mutable `buf_ids` + `indir_buf`
;;     marked as BOTH `reads` and `writes` (`region = 'all`), so NO hazard can
;;     ever be missed while unrelated branches with disjoint buffers still overlap!
(def (dag-extract-conservative-node (tape : :u8vector) (rec-idx : :fixnum)) => dag-node
  (let* ((base (fxarithmetic-shift-left rec-idx 8))
         (kind (u8-ref-u32-le tape base)))
    (if (or (fx= kind 3) (fx= kind 4) (fx= kind 5) (fx= kind 6))
      (make-dag-node '() '() #t)
      (let* ((nb   (fxmin 12 (##u8vector-ref tape (fx+ base 40))))
             (ibuf (if (fx= kind 2) (u8-ref-u32-le tape (fx+ base 32)) #x0FFFFFFF))
             (acc  '()))
        (when (and (fx= kind 2) (dag-mutable-device-handle? ibuf))
          (set! acc (cons (make-dag-access ibuf 'all) acc)))
        (let lp ((j 0) (xs acc))
          (if (fx>= j nb)
            (if (null? xs)
              (make-dag-node '() '() #t)
              (make-dag-node xs xs #f))
            (let ((h (u8-ref-u32-le tape (fx+ base (fx+ 44 (fx* j 4))))))
              (if (dag-mutable-device-handle? h)
                (lp (fx+ j 1) (cons (make-dag-access h 'all) xs))
                (lp (fx+ j 1) xs)))))))))

;; ============================================================================
;; 2. Topological Wave-Level Scheduler (`computeNodeLevel_strictly_after_conflict`)
;; ============================================================================

;; Returns `(values levels-s32vector max-level)` for `nodes[0..n-1]`.
;; Guarantees: ∀ k < i, (dag-nodes-conflict? nodes[k] nodes[i]) => levels[k] < levels[i].
(def (dag-compute-levels (nodes : :vector))
  (let* ((n    (vector-length nodes))
         (lvls (make-s32vector n 0))
         (maxl 0))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) (values lvls maxl))
      (let* ((cur (:- (vector-ref nodes i) dag-node))
             (lvl (let lp ((j 0) (acc 0 :- :fixnum)) => :fixnum
                    (if (fx>= j i)
                      acc
                      (let ((pj (:- (vector-ref nodes j) dag-node))
                            (lj (s32vector-ref lvls j)))
                        (lp (fx+ j 1)
                            (if (and (fx>= (fx+ lj 1) acc)
                                     (dag-nodes-conflict? pj cur))
                              (fx+ lj 1)
                              acc)))))))
        (s32vector-set! lvls i lvl)
        (when (fx> lvl maxl) (set! maxl lvl))))))

;; Pure ALAP (As-Late-As-Possible) topological leveling (`Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean`):
;; shifts non-critical branches out of early tiny-prefix levels while strictly preserving
;; `∀ i < j, (dag-nodes-conflict? nodes[i] nodes[j]) => alap[i] < alap[j]` and `asap[i] <= alap[i] <= maxl`.
(def (dag-compute-alap-levels (nodes : :vector))
  (let-values (((asap maxl) (dag-compute-levels nodes)))
    (let* ((n    (vector-length nodes))
           (alap (make-s32vector n maxl)))
      (do ((i (fx- n 1) (fx- i 1))) ((fx< i 0) (values alap maxl))
        (let* ((ni (:- (vector-ref nodes i) dag-node))
               (lv (let lp ((j (fx+ i 1)) (best maxl :- :fixnum)) => :fixnum
                     (if (fx>= j n)
                       best
                       (let ((cand (fx- (s32vector-ref alap j) 1)))
                         (lp (fx+ j 1)
                             (if (and (fx< cand best)
                                      (dag-nodes-conflict? ni (:- (vector-ref nodes j) dag-node)))
                               cand
                               best)))))))
          (s32vector-set! alap i (fxmax (s32vector-ref asap i) lv)))))))

;; Body-Aligned (`ALAP-1` when `slack >= 2`) topological leveling
;; (`Pillar6BodyAlignedDagTileCliffAndAstMultihopLaw.lean` Section 1):
;;   - Fixes critical-path nodes (`asap == alap`), never stalling tiny router/coalesce prefixes.
;;   - Aligns slack-bearing parallel branches (e.g. Dense FFN alongside Coalesced MoE) directly
;;     into the heavy compute body levels (`COLD_GU ∥ HOT_GU ∥ dense_GLU`, `COLD_DN ∥ HOT_DN ∥ dense_DN`).
;;   - Backward hazard preservation pass guarantees `∀ i < j, conflict(i,j) => out[i] < out[j]` (100% 0-ULP).
(def (dag-compute-body-aligned-levels (nodes : :vector))
  (let-values (((asap maxl) (dag-compute-levels nodes)))
    (let-values (((alap _m2) (dag-compute-alap-levels nodes)))
      (let* ((n   (vector-length nodes))
             (out (make-s32vector n 0)))
        (do ((i 0 (fx+ i 1))) ((fx>= i n))
          (let ((a (s32vector-ref asap i))
                (b (s32vector-ref alap i)))
            (s32vector-set! out i (if (fx>= (fx- b a) 2) (fx- b 1) b))))
        (do ((i (fx- n 1) (fx- i 1))) ((fx< i 0) (values out maxl))
          (let ((ni  (:- (vector-ref nodes i) dag-node))
                (cur (s32vector-ref out i)))
            (let lp ((j (fx+ i 1)) (best cur))
              (if (fx>= j n)
                (s32vector-set! out i (fxmax (s32vector-ref asap i) best))
                (let ((lim (fx- (s32vector-ref out j) 1)))
                  (lp (fx+ j 1)
                      (if (and (fx< lim best)
                               (dag-nodes-conflict? ni (:- (vector-ref nodes j) dag-node)))
                        lim
                        best)))))))))))

;; ============================================================================
;; 3. Pos-Patch Bijection & Single-Block Concurrent Tape Compiler
;; ============================================================================

(def (dag-remap-patch-byte-offset (out-idx : :s32vector) (old-byte-off : :fixnum)) => :fixnum
  (let* ((old-rec (fxarithmetic-shift-right old-byte-off 8))
         (field   (fxand old-byte-off 255))
         (new-rec (if (and (fx>= old-rec 0) (fx< old-rec (s32vector-length out-idx)))
                    (s32vector-ref out-idx old-rec)
                    old-rec)))
    (fxior (fxarithmetic-shift-left new-rec 8) field)))

(def (dag-remap-patch-u32vector (out-idx : :s32vector) (offs : :u32vector)) => :u32vector
  (let* ((m   (u32vector-length offs))
         (res (make-u32vector m 0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k m) res)
      (u32vector-set! res k (dag-remap-patch-byte-offset out-idx (u32vector-ref offs k))))))

(def (dag-remap-patch-vector (out-idx : :s32vector) (offs : :vector)) => :vector
  (let* ((m   (vector-length offs))
         (res (make-vector m 0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k m) res)
      (vector-set! res k (dag-remap-patch-byte-offset out-idx (:- (vector-ref offs k) :fixnum))))))

;; Bijectively remap stride-4 packed `compiled-tape-template` batch-patch quads
;; `[byte-off kind arg1 arg2 ...]`, preserving `kind`/`arg1`/`arg2` verbatim.
(def (dag-remap-batch-quads (out-idx : :s32vector) (bt-quads : :u32vector)) => :u32vector
  (let* ((qlen (u32vector-length bt-quads))
         (res  (make-u32vector qlen 0)))
    (do ((j 0 (fx+ j 4))) ((fx>= j qlen) res)
      (u32vector-set! res j         (dag-remap-patch-byte-offset out-idx (u32vector-ref bt-quads j)))
      (u32vector-set! res (fx+ j 1) (u32vector-ref bt-quads (fx+ j 1)))
      (u32vector-set! res (fx+ j 2) (u32vector-ref bt-quads (fx+ j 2)))
      (u32vector-set! res (fx+ j 3) (u32vector-ref bt-quads (fx+ j 3))))))

(def (%record-is-compute? (tape : :u8vector) (rec-idx : :fixnum)) => :boolean
  (let ((k (u8-ref-u32-le tape (fxarithmetic-shift-left rec-idx 8))))
    (or (fx= k 0) (fx= k 1) (fx= k 2))))

(def (%record-wants-concurrent-flag? (tape : :u8vector) (rec-idx : :fixnum)) => :boolean
  (let ((k (u8-ref-u32-le tape (fxarithmetic-shift-left rec-idx 8))))
    (or (fx= k 0) (fx= k 1) (fx= k 2) (fx= k 5))))

;; Compile one contiguous tape slice `[0..n-1]` into a concurrent Metal/GPU tape:
;;   - Groups records into topological levels `0..max-level` (preserving relative order
;;     within each level for deterministic replay)
;;   - Marks compute + `USE_WEIGHTS` records with `+gpu-flag-concurrent+`
;;   - Emits `+gpu-disp-barrier+` strictly between consecutive levels when a prior
;;     concurrent compute dispatch has run and the next level also contains compute
;;   - Remaps `p0-offs` and `p1-offs` via exact injective `out-idx` bijection
;; Returns `(values out-tape out-nd out-p0 out-p1 barriers-emitted barriers-saved)`.
(def (dag-compile-concurrent-tape!
       (src-tape : :u8vector) (nodes : :vector)
       (p0-offs : :u32vector) (p1-offs : :u32vector))
  (let ((n (vector-length nodes)))
    (if (fx<= n 1)
      (let ((out (make-u8vector (fx* (fxmax 1 n) +gpu-dispatch-record-bytes+) 0)))
        (when (fx= n 1)
          (subu8vector-move! src-tape 0 +gpu-dispatch-record-bytes+ out 0)
          (when (%record-wants-concurrent-flag? out 0)
            (tape-record-set-concurrent! out 0 #t)))
        (values out n p0-offs p1-offs 0 0))
      (let-values (((lvls maxl) (dag-compute-body-aligned-levels nodes)))
        (let* ((n-lvls   (fx+ maxl 1))
               (buckets  (make-vector n-lvls '()))
               (has-cmp  (make-vector n-lvls #f))
               (out-idx  (make-s32vector n 0))
               (n-cmp    0))
          ;; Bucket indices in reverse, then reverse each bucket to preserve source order
          (do ((i 0 (fx+ i 1))) ((fx>= i n))
            (let ((l (s32vector-ref lvls i)))
              (vector-set! buckets l (cons i (vector-ref buckets l)))
              (when (%record-is-compute? src-tape i)
                (vector-set! has-cmp l #t)
                (set! n-cmp (fx+ n-cmp 1)))))
          (let* ((out-cap  (fx+ n n-lvls))
                 (out-tape (make-u8vector (fx* out-cap +gpu-dispatch-record-bytes+) 0))
                 (cur      0)
                 (prev-cmp? #f)
                 (n-bars   0))
            (do ((l 0 (fx+ l 1))) ((fx>= l n-lvls))
              (let ((idxs (reverse (vector-ref buckets l)))
                    (lc?  (vector-ref has-cmp l)))
                (when (and prev-cmp? lc?)
                  (pack-gpu-barrier-256b! out-tape cur)
                  (set! cur (fx+ cur 1))
                  (set! n-bars (fx+ n-bars 1)))
                (let lp ((xs idxs))
                  (when (pair? xs)
                    (let* ((old-i (:- (car xs) :fixnum))
                           (soff  (fxarithmetic-shift-left old-i 8))
                           (doff  (fxarithmetic-shift-left cur 8)))
                      (subu8vector-move! src-tape soff (fx+ soff +gpu-dispatch-record-bytes+) out-tape doff)
                      (when (%record-wants-concurrent-flag? out-tape cur)
                        (tape-record-set-concurrent! out-tape cur #t))
                      (s32vector-set! out-idx old-i cur)
                      (set! cur (fx+ cur 1))
                      (lp (cdr xs)))))
                (when lc? (set! prev-cmp? #t))
                ;; Blits end the compute encoder, so no barrier is needed after a blit-only level
                (when (and (not lc?) (pair? idxs))
                  (let ((k0 (u8-ref-u32-le src-tape (fxarithmetic-shift-left (:- (car idxs) :fixnum) 8))))
                    (when (or (fx= k0 3) (fx= k0 4))
                      (set! prev-cmp? #f))))))
            (let* ((trimmed (make-u8vector (fx* cur +gpu-dispatch-record-bytes+) 0))
                   (new-p0  (dag-remap-patch-u32vector out-idx p0-offs))
                   (new-p1  (dag-remap-patch-u32vector out-idx p1-offs))
                   (serial-bars (fxmax 0 (fx- n-cmp 1)))
                   (saved   (fxmax 0 (fx- serial-bars n-bars))))
              (subu8vector-move! out-tape 0 (fx* cur +gpu-dispatch-record-bytes+) trimmed 0)
              (values trimmed cur new-p0 new-p1 n-bars saved))))))))

;; Compile one contiguous tape slice `[0..n-1]` while remapping an arbitrary vector of
;; dynamic u32 byte patch offsets (`MultiSlicePatchDagAndActuatorCacheLaw.lean` Section 3).
;; Returns `(values out-tape out-nd remapped-patch-vec barriers-emitted barriers-saved)`.
(def (dag-compile-concurrent-tape-with-patches!
       (src-tape : :u8vector) (nodes : :vector) (patch-offs : :vector))
  (let* ((m  (vector-length patch-offs))
         (p0 (make-u32vector m 0))
         (p1 (make-u32vector 0 0)))
    (do ((k 0 (fx+ k 1))) ((fx>= k m))
      (u32vector-set! p0 k (:- (vector-ref patch-offs k) :fixnum)))
    (let-values (((out cur new-p0 _new-p1 nbars nsav)
                  (dag-compile-concurrent-tape! src-tape nodes p0 p1)))
      (let ((rv (make-vector m 0)))
        (do ((k 0 (fx+ k 1))) ((fx>= k m))
          (vector-set! rv k (u32vector-ref new-p0 k)))
        (values out cur rv nbars nsav)))))

;; Profitability law for Metal `MTLDispatchTypeConcurrent` vs `MTLDispatchTypeSerial`
;; (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean` Theorems 3-4):
;; strictly rejects serial chains (`saved == 0`, eliminating ~11 us/barrier flush tax).
(def (dag-concurrent-profitable?
       (n-cmp : :fixnum) (n-bars : :fixnum) (min-saved-pct : :fixnum := 10)) => :boolean
  (let* ((serial-bars (fxmax 0 (fx- n-cmp 1)))
         (saved       (fxmax 0 (fx- serial-bars n-bars))))
    (and (fx>= n-cmp 2)
         (fx>= saved 1)
         (>= (* saved 100) (* n-cmp (fxmax 0 min-saved-pct))))))

;; Inspect whether any compute record in `tape[0..nd)` has `+gpu-flag-concurrent+` set.
(def (dag-tape-concurrent? (tape : :u8vector) (nd : :fixnum)) => :boolean
  (let lp ((i 0))
    (if (fx>= i nd)
      #f
      (if (and (%record-is-compute? tape i)
               (not (fx= (fxand (##u8vector-ref tape (fx+ (fxarithmetic-shift-left i 8) 42))
                                +gpu-flag-concurrent+)
                         0)))
        #t
        (lp (fx+ i 1))))))

;; Exact-DAG Profitability-Gated Adaptive Compiler
;; (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean` Section 1):
;; Runs exact read/write slice DAG hazard analysis; emits concurrent tape ONLY when
;; `(dag-concurrent-profitable? n-cmp n-bars min-saved-pct)` holds, otherwise emits a
;; clean serial tape (`0` explicit barriers, identity patch offsets, `conc? = #f`).
;; Returns `(values out-tape out-nd remapped-patch-vec barriers-emitted barriers-saved conc?)`.
(def (dag-compile-adaptive-tape-with-patches!
       (src-tape : :u8vector) (nodes : :vector) (patch-offs : :vector)
       (min-saved-pct : :fixnum := 10))
  (let* ((n     (vector-length nodes))
         (n-cmp (let lp ((i 0) (c 0))
                  (if (fx>= i n) c
                    (lp (fx+ i 1) (if (%record-is-compute? src-tape i) (fx+ c 1) c))))))
    (let-values (((du dnd rpv nbars nsav)
                  (dag-compile-concurrent-tape-with-patches! src-tape nodes patch-offs)))
      (if (dag-concurrent-profitable? n-cmp nbars min-saved-pct)
        (values du dnd rpv nbars nsav #t)
        (let* ((nb (fx* n +gpu-dispatch-record-bytes+))
               (cp (make-u8vector (fxmax +gpu-dispatch-record-bytes+ nb) 0)))
          (when (fx> nb 0)
            (subu8vector-move! src-tape 0 nb cp 0)
            (do ((i 0 (fx+ i 1))) ((fx>= i n))
              (when (%record-wants-concurrent-flag? cp i)
                (tape-record-set-concurrent! cp i #f))))
          (values cp n patch-offs 0 0 #f))))))

;; Fuse two compiled tapes (`a-tape[0..a-nd)`, `b-tape[0..b-nd)`) into destination
;; buffer `dst-tape` with an explicit `+gpu-disp-barrier+` record strictly iff BOTH
;; segments run in a shared concurrent encoder (`Pillar5ExactDiffusionDagDynamicConfigAndAstLaw.lean`
;; Theorem 5). Mode switches (`conc -> serial` or `serial -> conc`) rely on Metal's
;; guaranteed inter-encoder hazard ordering with zero redundant barrier record!
(def (dag-fuse-adaptive-tapes!
       (dst-tape : :u8vector)
       (a-tape : :u8vector) (a-nd : :fixnum) (a-conc? : :boolean)
       (b-tape : :u8vector) (b-nd : :fixnum) (b-conc? : :boolean)) => :fixnum
  (if (and a-conc? b-conc?)
    (dag-fuse-concurrent-tapes-with-barrier! dst-tape a-tape a-nd b-tape b-nd)
    (let* ((tot   (fx+ a-nd b-nd))
           (cap-d (fxquotient (u8vector-length dst-tape) +gpu-dispatch-record-bytes+)))
      (if (or (fx< a-nd 0) (fx< b-nd 0) (fx> tot cap-d))
        -1
        (begin
          (when (fx> a-nd 0)
            (subu8vector-move! a-tape 0 (fx* a-nd +gpu-dispatch-record-bytes+) dst-tape 0))
          (when (fx> b-nd 0)
            (subu8vector-move! b-tape 0 (fx* b-nd +gpu-dispatch-record-bytes+)
                               dst-tape (fx* a-nd +gpu-dispatch-record-bytes+)))
          tot)))))

;; Fuse two compiled concurrent tapes (`a-tape[0..a-nd)`, `b-tape[0..b-nd)`) into destination
;; buffer `dst-tape` with one explicit `+gpu-disp-barrier+` record between them
;; (`MultiSlicePatchDagAndActuatorCacheLaw.lean` Section 4), preserving zero encoder switches.
;; Returns total record count `a-nd + 1 + b-nd`, or `-1` if `dst-tape` is too small.
(def (dag-fuse-concurrent-tapes-with-barrier!
       (dst-tape : :u8vector)
       (a-tape : :u8vector) (a-nd : :fixnum)
       (b-tape : :u8vector) (b-nd : :fixnum)) => :fixnum
  (let* ((tot   (fx+ a-nd 1 b-nd))
         (cap-d (fxquotient (u8vector-length dst-tape) +gpu-dispatch-record-bytes+)))
    (if (or (fx< a-nd 0) (fx< b-nd 0) (fx> tot cap-d))
      -1
      (begin
        (when (fx> a-nd 0)
          (subu8vector-move! a-tape 0 (fx* a-nd +gpu-dispatch-record-bytes+) dst-tape 0))
        (pack-gpu-barrier-256b! dst-tape a-nd)
        (when (fx> b-nd 0)
          (subu8vector-move! b-tape 0 (fx* b-nd +gpu-dispatch-record-bytes+)
                             dst-tape (fx* (fx+ a-nd 1) +gpu-dispatch-record-bytes+)))
        tot))))

;; ============================================================================
;; 4. Segmented Multi-Core Parallel Block DAG Compiler (SMP-Ready Pure Combinator)
;; ============================================================================

;; Partition `nodes[0..n-1]` at `hard-fence? = #t` boundaries into independent
;; DAG blocks `[s_k .. e_k)`, compile each block independently (via optional
;; `par-map-fn` such as Gambit SMP `ws-steal-pool`!), stitch into one flat
;; concurrent tape, and remap `p0-offs` / `p1-offs` bijectively!
;; Returns `(values out-tape out-nd out-p0 out-p1 total-barriers total-saved)`.
(def (%dag-compile-segmented-core!
       (src-tape : :u8vector) (nodes : :vector) (par-map-fn #f))
  (let ((n (vector-length nodes))
        (blocks '()))
    (let lp ((i 0) (seg-s 0))
      (cond
        ((fx>= i n)
         (when (fx> i seg-s)
           (set! blocks (cons (cons seg-s i) blocks))))
        ((dag-node-hard-fence? (:- (vector-ref nodes i) dag-node))
         (when (fx> i seg-s)
           (set! blocks (cons (cons seg-s i) blocks)))
         (set! blocks (cons (cons i (fx+ i 1)) blocks))
         (lp (fx+ i 1) (fx+ i 1)))
        (else
         (lp (fx+ i 1) seg-s))))
    (let* ((ord-blocks (reverse blocks))
           (compile-blk
             (lambda (rng)
               (let* ((s   (:- (car rng) :fixnum))
                      (e   (:- (cdr rng) :fixnum))
                      (len (fx- e s)))
                 (if (fx= len 1)
                   (let* ((u1   (make-u8vector +gpu-dispatch-record-bytes+ 0))
                          (soff (fxarithmetic-shift-left s 8))
                          (k0   (u8-ref-u32-le src-tape soff))
                          (cmp? (or (fx= k0 0) (fx= k0 1) (fx= k0 2)))
                          (blt? (or (fx= k0 3) (fx= k0 4))))
                     (subu8vector-move! src-tape soff (fx+ soff +gpu-dispatch-record-bytes+) u1 0)
                     (when (or cmp? (fx= k0 5))
                       (tape-record-set-concurrent! u1 0 #t))
                     (vector s e u1 1 (make-s32vector 1 0) 0 0 cmp? blt? (if cmp? 1 0)))
                   (let ((sub-nodes (make-vector len #f))
                         (sub-u8    (make-u8vector (fx* len +gpu-dispatch-record-bytes+) 0)))
                     (subu8vector-move! src-tape (fxarithmetic-shift-left s 8)
                                        (fxarithmetic-shift-left e 8) sub-u8 0)
                     (do ((k 0 (fx+ k 1))) ((fx>= k len))
                       (vector-set! sub-nodes k (vector-ref nodes (fx+ s k))))
                     (let-values (((lvls maxl) (dag-compute-body-aligned-levels sub-nodes)))
                       (let* ((n-lvls   (fx+ maxl 1))
                              (buckets  (make-vector n-lvls '()))
                              (has-cmp  (make-vector n-lvls #f))
                              (loc-idx  (make-s32vector len 0))
                              (n-cmp    0))
                         (do ((k 0 (fx+ k 1))) ((fx>= k len))
                           (let ((l (s32vector-ref lvls k)))
                             (vector-set! buckets l (cons k (vector-ref buckets l)))
                             (when (%record-is-compute? sub-u8 k)
                               (vector-set! has-cmp l #t)
                               (set! n-cmp (fx+ n-cmp 1)))))
                         (let* ((out-u8 (make-u8vector (fx* (fx+ len n-lvls) +gpu-dispatch-record-bytes+) 0))
                                (cur 0) (prev-c? #f) (nbars 0))
                           (do ((l 0 (fx+ l 1))) ((fx>= l n-lvls))
                             (let ((idxs (reverse (vector-ref buckets l)))
                                   (lc?  (vector-ref has-cmp l)))
                               (when (and prev-c? lc?)
                                 (pack-gpu-barrier-256b! out-u8 cur)
                                 (set! cur (fx+ cur 1))
                                 (set! nbars (fx+ nbars 1)))
                               (let clp ((xs idxs))
                                 (when (pair? xs)
                                   (let* ((ok   (:- (car xs) :fixnum))
                                          (soff (fxarithmetic-shift-left ok 8))
                                          (doff (fxarithmetic-shift-left cur 8)))
                                     (subu8vector-move! sub-u8 soff (fx+ soff +gpu-dispatch-record-bytes+) out-u8 doff)
                                     (when (%record-wants-concurrent-flag? out-u8 cur)
                                       (tape-record-set-concurrent! out-u8 cur #t))
                                     (s32vector-set! loc-idx ok cur)
                                     (set! cur (fx+ cur 1))
                                     (clp (cdr xs)))))
                               (when lc? (set! prev-c? #t))))
                           (let ((saved (fxmax 0 (fx- (fxmax 0 (fx- n-cmp 1)) nbars))))
                             (vector s e out-u8 cur loc-idx nbars saved (fx> n-cmp 0) #f n-cmp))))))))))
           (compiled (if (and (procedure? par-map-fn) (fx>= (length ord-blocks) 4))
                       (par-map-fn compile-blk ord-blocks)
                       (map compile-blk ord-blocks)))
           (tot-cap  (let lp ((xs compiled) (c 0))
                       (if (null? xs) (fx+ c (length compiled))
                         (lp (cdr xs) (fx+ c (:- (vector-ref (car xs) 3) :fixnum))))))
           (out-tape (make-u8vector (fx* tot-cap +gpu-dispatch-record-bytes+) 0))
           (out-idx  (make-s32vector n 0))
           (cur      0) (prev-c? #f) (tot-bars 0) (tot-sav 0) (tot-cmp 0))
      (for-each
        (lambda (bv)
          (let* ((s     (:- (vector-ref bv 0) :fixnum))
                 (e     (:- (vector-ref bv 1) :fixnum))
                 (bu8   (:- (vector-ref bv 2) :u8vector))
                 (bnd   (:- (vector-ref bv 3) :fixnum))
                 (lidx  (:- (vector-ref bv 4) :s32vector))
                 (nbars (:- (vector-ref bv 5) :fixnum))
                 (nsav  (:- (vector-ref bv 6) :fixnum))
                 (has-c (vector-ref bv 7))
                 (is-bl (vector-ref bv 8))
                 (ncmp  (:- (vector-ref bv 9) :fixnum)))
            (when (and prev-c? has-c)
              (pack-gpu-barrier-256b! out-tape cur)
              (set! cur (fx+ cur 1))
              (set! tot-bars (fx+ tot-bars 1)))
            (subu8vector-move! bu8 0 (fx* bnd +gpu-dispatch-record-bytes+)
                               out-tape (fxarithmetic-shift-left cur 8))
            (let ((len (fx- e s)))
              (do ((k 0 (fx+ k 1))) ((fx>= k len))
                (s32vector-set! out-idx (fx+ s k) (fx+ cur (s32vector-ref lidx k)))))
            (set! cur (fx+ cur bnd))
            (set! tot-bars (fx+ tot-bars nbars))
            (set! tot-sav (fx+ tot-sav nsav))
            (set! tot-cmp (fx+ tot-cmp ncmp))
            (cond (has-c (set! prev-c? #t)) (is-bl (set! prev-c? #f)))))
        compiled)
      (let ((trimmed (make-u8vector (fx* cur +gpu-dispatch-record-bytes+) 0)))
        (subu8vector-move! out-tape 0 (fx* cur +gpu-dispatch-record-bytes+) trimmed 0)
        (values trimmed cur out-idx tot-bars tot-sav tot-cmp)))))

(def (dag-compile-segmented-concurrent-tape!
       (src-tape : :u8vector) (nodes : :vector)
       (p0-offs : :u32vector) (p1-offs : :u32vector)
       (par-map-fn #f))
  (if (fx<= (vector-length nodes) 1)
    (dag-compile-concurrent-tape! src-tape nodes p0-offs p1-offs)
    (let-values (((trimmed cur out-idx tot-bars tot-sav _tot-cmp)
                  (%dag-compile-segmented-core! src-tape nodes par-map-fn)))
      (values trimmed cur
              (dag-remap-patch-u32vector out-idx p0-offs)
              (dag-remap-patch-u32vector out-idx p1-offs)
              tot-bars tot-sav))))

;; Universal Profitability-Gated Segmented Concurrent Template Compiler:
;; Compiles a cached dyadic `compiled-tape-template` (`src-tape`, `p0`, `p1`, `bt-quads`)
;; into `MTLDispatchTypeConcurrent` strictly when `dag-concurrent-profitable?` holds;
;; otherwise returns the serial tape unchanged (`0` explicit barriers, `conc? = #f`).
;; Returns `(values out-tape out-nd new-p0 new-p1 new-bt barriers-emitted barriers-saved conc?)`.
(def (dag-compile-segmented-concurrent-template!
       (src-tape : :u8vector) (nodes : :vector)
       (p0-offs : :u32vector) (p1-offs : :u32vector) (bt-quads : :u32vector)
       (min-saved-pct : :fixnum := 10) (par-map-fn #f))
  (let ((n (vector-length nodes)))
    (if (fx<= n 1)
      (values src-tape n p0-offs p1-offs bt-quads 0 0 #f)
      (let-values (((trimmed cur out-idx tot-bars tot-sav tot-cmp)
                    (%dag-compile-segmented-core! src-tape nodes par-map-fn)))
        ;; Evaluate profitability strictly from exact intra-block `tot-sav` so
        ;; `MTLBlitCommandEncoder` boundaries (`is-bl = #t`, which reduce `tot-bars`
        ;; without providing GPU parallelism) never falsely promote serial chains.
        (if (dag-concurrent-profitable?
              tot-cmp
              (fxmax 0 (fx- (fxmax 0 (fx- tot-cmp 1)) tot-sav))
              min-saved-pct)
          (values trimmed cur
                  (dag-remap-patch-u32vector out-idx p0-offs)
                  (dag-remap-patch-u32vector out-idx p1-offs)
                  (dag-remap-batch-quads out-idx bt-quads)
                  tot-bars tot-sav #t)
          (values src-tape n p0-offs p1-offs bt-quads 0 0 #f))))))

;; Per-Layer Marked Concurrent Block DAG Compiler:
;; Partitions `nodes[0..n-1]` at BOTH `hard-fence? = #t` boundaries AND every record
;; index listed in `mark-idxs` (e.g. per-layer suffix-slice boundaries `sd[0..L-1]`),
;; compiles each independent block with `dag-compute-body-aligned-levels` (optionally
;; in parallel via Gambit SMP `par-map-fn`), inserts `+gpu-disp-barrier+` strictly
;; between compute levels & blocks, and bijectively remaps `p0-offs`, `p1-offs`,
;; `extra-offs` (e.g. in-place floor patch byte offsets), AND `mark-idxs` (to the
;; exact compiled start record index of each marked block).
;; Returns `(values out-tape out-nd new-p0 new-p1 new-extra new-marks tot-bars tot-sav)`.
(def (dag-compile-concurrent-blocks-with-marks!
       (src-tape : :u8vector) (nodes : :vector)
       (p0-offs : :u32vector) (p1-offs : :u32vector)
       (extra-offs : :u32vector) (mark-idxs : :s32vector)
       (par-map-fn #f))
  (let* ((n  (vector-length nodes))
         (nm (s32vector-length mark-idxs)))
    (if (fx<= n 1)
      (let-values (((u nd np0 np1 nb ns) (dag-compile-concurrent-tape! src-tape nodes p0-offs p1-offs)))
        (values u nd np0 np1 extra-offs mark-idxs nb ns))
      (let ((is-mark (make-u8vector n 0)))
        (do ((k 0 (fx+ k 1))) ((fx>= k nm))
          (let ((m (s32vector-ref mark-idxs k)))
            (when (and (fx>= m 0) (fx< m n))
              (##u8vector-set! is-mark m 1))))
        (let ((blocks '()))
          (let lp ((i 0) (seg-s 0))
            (cond
              ((fx>= i n)
               (when (fx> i seg-s)
                 (set! blocks (cons (cons seg-s i) blocks))))
              ((dag-node-hard-fence? (:- (vector-ref nodes i) dag-node))
               (when (fx> i seg-s)
                 (set! blocks (cons (cons seg-s i) blocks)))
               (set! blocks (cons (cons i (fx+ i 1)) blocks))
               (lp (fx+ i 1) (fx+ i 1)))
              ((and (fx> i seg-s) (not (fx= (##u8vector-ref is-mark i) 0)))
               (set! blocks (cons (cons seg-s i) blocks))
               (lp (fx+ i 1) i))
              (else
               (lp (fx+ i 1) seg-s))))
          (let* ((ord-blocks (reverse blocks))
                 (compile-blk
                   (lambda (rng)
                     (let* ((s   (:- (car rng) :fixnum))
                            (e   (:- (cdr rng) :fixnum))
                            (len (fx- e s)))
                       (if (fx= len 1)
                         (let* ((u1   (make-u8vector +gpu-dispatch-record-bytes+ 0))
                                (soff (fxarithmetic-shift-left s 8))
                                (k0   (u8-ref-u32-le src-tape soff))
                                (cmp? (or (fx= k0 0) (fx= k0 1) (fx= k0 2)))
                                (blt? (or (fx= k0 3) (fx= k0 4))))
                           (subu8vector-move! src-tape soff (fx+ soff +gpu-dispatch-record-bytes+) u1 0)
                           (when (or cmp? (fx= k0 5))
                             (tape-record-set-concurrent! u1 0 #t))
                           (vector s e u1 1 (make-s32vector 1 0) 0 0 cmp? blt?))
                         (let ((sub-nodes (make-vector len #f))
                               (sub-u8    (make-u8vector (fx* len +gpu-dispatch-record-bytes+) 0)))
                           (subu8vector-move! src-tape (fxarithmetic-shift-left s 8)
                                              (fxarithmetic-shift-left e 8) sub-u8 0)
                           (do ((k 0 (fx+ k 1))) ((fx>= k len))
                             (vector-set! sub-nodes k (vector-ref nodes (fx+ s k))))
                           (let-values (((lvls maxl) (dag-compute-body-aligned-levels sub-nodes)))
                             (let* ((n-lvls   (fx+ maxl 1))
                                    (buckets  (make-vector n-lvls '()))
                                    (has-cmp  (make-vector n-lvls #f))
                                    (loc-idx  (make-s32vector len 0))
                                    (n-cmp    0))
                               (do ((k 0 (fx+ k 1))) ((fx>= k len))
                                 (let ((l (s32vector-ref lvls k)))
                                   (vector-set! buckets l (cons k (vector-ref buckets l)))
                                   (when (%record-is-compute? sub-u8 k)
                                     (vector-set! has-cmp l #t)
                                     (set! n-cmp (fx+ n-cmp 1)))))
                               (let* ((out-u8 (make-u8vector (fx* (fx+ len n-lvls) +gpu-dispatch-record-bytes+) 0))
                                      (cur 0) (prev-c? #f) (nbars 0))
                                 (do ((l 0 (fx+ l 1))) ((fx>= l n-lvls))
                                   (let ((idxs (reverse (vector-ref buckets l)))
                                         (lc?  (vector-ref has-cmp l)))
                                     (when (and prev-c? lc?)
                                       (pack-gpu-barrier-256b! out-u8 cur)
                                       (set! cur (fx+ cur 1))
                                       (set! nbars (fx+ nbars 1)))
                                     (let clp ((xs idxs))
                                       (when (pair? xs)
                                         (let* ((ok   (:- (car xs) :fixnum))
                                                (soff (fxarithmetic-shift-left ok 8))
                                                (doff (fxarithmetic-shift-left cur 8)))
                                           (subu8vector-move! sub-u8 soff (fx+ soff +gpu-dispatch-record-bytes+) out-u8 doff)
                                           (when (%record-wants-concurrent-flag? out-u8 cur)
                                             (tape-record-set-concurrent! out-u8 cur #t))
                                           (s32vector-set! loc-idx ok cur)
                                           (set! cur (fx+ cur 1))
                                           (clp (cdr xs)))))
                                     (when lc? (set! prev-c? #t))))
                                 (let ((saved (fxmax 0 (fx- (fxmax 0 (fx- n-cmp 1)) nbars))))
                                   (vector s e out-u8 cur loc-idx nbars saved (fx> n-cmp 0) #f))))))))))
                 (compiled (if (and (procedure? par-map-fn) (fx>= (length ord-blocks) 4))
                             (par-map-fn compile-blk ord-blocks)
                             (map compile-blk ord-blocks)))
                 (tot-cap  (let lp ((xs compiled) (c 0))
                             (if (null? xs) (fx+ c (length compiled))
                               (lp (cdr xs) (fx+ c (:- (vector-ref (car xs) 3) :fixnum))))))
                 (out-tape (make-u8vector (fx* tot-cap +gpu-dispatch-record-bytes+) 0))
                 (out-idx  (make-s32vector n 0))
                 (blk-out  (make-s32vector n -1))
                 (cur      0)
                 (prev-c?  #f)
                 (tot-bars 0)
                 (tot-sav  0))
            (for-each
              (lambda (bv)
                (let* ((s     (:- (vector-ref bv 0) :fixnum))
                       (e     (:- (vector-ref bv 1) :fixnum))
                       (bu8   (:- (vector-ref bv 2) :u8vector))
                       (bnd   (:- (vector-ref bv 3) :fixnum))
                       (lidx  (:- (vector-ref bv 4) :s32vector))
                       (nbars (:- (vector-ref bv 5) :fixnum))
                       (nsav  (:- (vector-ref bv 6) :fixnum))
                       (has-c (vector-ref bv 7))
                       (is-bl (vector-ref bv 8)))
                  (when (and prev-c? has-c)
                    (pack-gpu-barrier-256b! out-tape cur)
                    (set! cur (fx+ cur 1))
                    (set! tot-bars (fx+ tot-bars 1)))
                  (s32vector-set! blk-out s cur)
                  (subu8vector-move! bu8 0 (fx* bnd +gpu-dispatch-record-bytes+)
                                     out-tape (fxarithmetic-shift-left cur 8))
                  (let ((len (fx- e s)))
                    (do ((k 0 (fx+ k 1))) ((fx>= k len))
                      (s32vector-set! out-idx (fx+ s k) (fx+ cur (s32vector-ref lidx k)))))
                  (set! cur (fx+ cur bnd))
                  (set! tot-bars (fx+ tot-bars nbars))
                  (set! tot-sav (fx+ tot-sav nsav))
                  (cond
                    (has-c (set! prev-c? #t))
                    (is-bl (set! prev-c? #f)))))
              compiled)
            (let* ((trimmed (make-u8vector (fx* cur +gpu-dispatch-record-bytes+) 0))
                   (new-p0  (dag-remap-patch-u32vector out-idx p0-offs))
                   (new-p1  (dag-remap-patch-u32vector out-idx p1-offs))
                   (new-ex  (dag-remap-patch-u32vector out-idx extra-offs))
                   (new-mk  (make-s32vector nm 0)))
              (do ((k 0 (fx+ k 1))) ((fx>= k nm))
                (let ((m (s32vector-ref mark-idxs k)))
                  (s32vector-set! new-mk k
                    (if (and (fx>= m 0) (fx< m n))
                      (let ((bo (s32vector-ref blk-out m)))
                        (if (fx>= bo 0) bo (s32vector-ref out-idx m)))
                      m))))
              (subu8vector-move! out-tape 0 (fx* cur +gpu-dispatch-record-bytes+) trimmed 0)
              (values trimmed cur new-p0 new-p1 new-ex new-mk tot-bars tot-sav))))))))

;; ============================================================================
;; 5. Fused Dual-Norm + Merge-Norm-Scale Peephole Admissibility (Lean Section 4)
;; ============================================================================

(def (dual-norm-merge-fusion-admissible?
       (yd-norm-ref-count : :fixnum) (ym-norm-ref-count : :fixnum)
       (yd-norm-buf : :fixnum) (ym-norm-buf : :fixnum) (x-buf : :fixnum)
       (eps1-eq-eps2? : :boolean) (eps2-eq-eps-post? : :boolean)) => :boolean
  (and (fx= yd-norm-ref-count 1)
       (fx= ym-norm-ref-count 1)
       (not (fx= yd-norm-buf ym-norm-buf))
       (not (fx= yd-norm-buf x-buf))
       (not (fx= ym-norm-buf x-buf))
       eps1-eq-eps2?
       eps2-eq-eps-post?))

(.def (ConcurrentTapeDagCompiler. self [AlgorithmEngineBase.])
  feature-name:        'concurrent-tape-dag-compiler
  implementation-name: 'pure-scheme-topological-island-dag-barrier-compiler
  zero-ulp-exact?:     #t
  .region-overlap?:    dag-region-overlap?
  .nodes-conflict?:    dag-nodes-conflict?
  .compute-levels:              dag-compute-levels
  .compute-alap-levels:         dag-compute-alap-levels
  .compute-body-aligned-levels: dag-compute-body-aligned-levels
  .compile-tape!:      dag-compile-concurrent-tape!
  .compile-adaptive!:  dag-compile-adaptive-tape-with-patches!
  .fuse-adaptive!:     dag-fuse-adaptive-tapes!
  .profitable?:        dag-concurrent-profitable?
  .compile-segmented!: dag-compile-segmented-concurrent-tape!
  .compile-template!:  dag-compile-segmented-concurrent-template!
  .compile-marked!:    dag-compile-concurrent-blocks-with-marks!)
