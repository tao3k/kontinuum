;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Slice-Aware Concurrent-DAG Compiler & Cached O(n-steps) Rollout Patcher
;;; for `1-Layer EAGLE-3 + 18K FR-Spec` (`runtime/epistemic-collapse/eagle-dag-compiler.ss`).
;;;
;;; Exploits mathematically exact fixnum-slice Coffman-Bernstein disjointness across:
;;;   - `state_pool[slot]` (`0 .. 15`), `out_toks[step]`, `out_meta[step]`,
;;;     and `kv_k/v['prefix | dst_kv_slot]` (matching `dag-region-overlap?` `eq?` law).
;;;   - Step 0 `concat -> mix/fc ∥ embed` overlap.
;;;   - Inter-step `18K FR-Spec LM-Head + TopK-Entropy ∥ Next Sibling Branch Transformer`
;;;     pipelining across speculative draft trees.
;;;   - Multi-pair pipelined KV grounding (`kv_write(i-1) ∥ concat(i) ∥ embed(i)`).
;;;
;;; Strictly ZERO C/FFI, ZERO raw OS mutexes, `0-ULP` bit-exact.

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-put-u32-le!)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 dag-node make-dag-access make-dag-node
                 dag-extract-conservative-node
                 dag-compile-adaptive-tape-with-patches!)
        (only-in :tao3k/kontinuum/runtime/wavefront/features/elastic-wavefront-moe/inram-strided-policy
                 wavefront-inram-concurrent-dag-enabled?)
        :tao3k/kontinuum/runtime/wavefront/device-program
        "eagle-keg3-codec.ss"
        "eagle-bottleneck-runtime.ss")

(export
  eagle-record-ground-pair-dag!
  eagle-compile-ground-dag-tape!
  eagle-record-rollout-step-dag!
  eagle-compile-rollout-dag-tape!
  eagle-pack-and-compile-rollout!
  eagle-rollout-cache-get-or-compile!
  eagle-rollout-cache-clear!
  eagle-rollout-dag-stats)

(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

;; Side concurrent-table keyed by engine object so `make-eagle-tree-draft-engine`
;; positional ABI stays 100% preserved.
;; Value box: `#(ht cache-hits cache-misses dag-tapes dag-bars-emit dag-bars-saved ground-tapes ground-bars-saved)`
(def +eagle-dag-state+ (make-concurrent-table 16 eq? eq?-hash))

(def (%eagle-dag-box eng) => :vector
  (let ((cur (concurrent-table-ref +eagle-dag-state+ eng #f)))
    (if (vector? cur)
      (:- cur :vector)
      (let ((b (vector (make-hash-table) 0 0 0 0 0 0 0)))
        (concurrent-table-set! +eagle-dag-state+ eng b)
        b))))

(def (eagle-rollout-cache-clear! eng) => :void
  (let ((b (concurrent-table-ref +eagle-dag-state+ eng #f)))
    (when (vector? b)
      (hash-clear! (vector-ref b 0))))
  (void))

(def (eagle-rollout-dag-stats eng) => :list
  (let ((b (concurrent-table-ref +eagle-dag-state+ eng #f)))
    (if (vector? b)
      `((rollout-cache-hits . ,(vector-ref b 1))
        (rollout-cache-misses . ,(vector-ref b 2))
        (rollout-dag-tapes . ,(vector-ref b 3))
        (rollout-dag-bars-emit . ,(vector-ref b 4))
        (rollout-dag-bars-saved . ,(vector-ref b 5))
        (ground-dag-tapes . ,(vector-ref b 6))
        (ground-dag-bars-saved . ,(vector-ref b 7)))
      '((rollout-cache-hits . 0) (rollout-cache-misses . 0)
        (rollout-dag-tapes . 0) (rollout-dag-bars-emit . 0) (rollout-dag-bars-saved . 0)
        (ground-dag-tapes . 0) (ground-dag-bars-saved . 0)))))

;; Helper: build `dag-node` from lists of `(buf-handle . region)` pairs.
(def (%mk-node (rds : :list) (wrs : :list)) => dag-node
  (make-dag-node
    (map (lambda (p) (make-dag-access (car p) (cdr p))) rds)
    (map (lambda (p) (make-dag-access (car p) (cdr p))) wrs)
    #f))

;; Record exact slice-aware DAG nodes for one `%ground-kv-pairs!` pair starting at `c0`.
;; Handles both low-rank (`8` dispatches) and full-rank (`6` or `8` dispatches).
(def (eagle-record-ground-pair-dag!
       (dnodes : :vector) (c0 : :fixnum) (lowrank? : :boolean) (dir2h? : :boolean)
       (lo : :fixnum) (md : :fixnum) (hi : :fixnum)
       (fused-3h : :fixnum) (state-pool : :fixnum) (tmp-emb : :fixnum)
       (tmp-2h : :fixnum) (tmp-h1 : :fixnum) (tmp-hn1 : :fixnum)
       (tmp-z : :fixnum) (tmp-zn : :fixnum) (tmp-qkv : :fixnum)
       (kv-k : :fixnum) (kv-v : :fixnum) (pos : :fixnum)) => :fixnum
  (let ((h-lo (%h-dev lo)) (h-md (%h-dev md)) (h-hi (%h-dev hi))
        (h-3h (%h-dev fused-3h)) (h-sp (%h-dev state-pool)) (h-em (%h-dev tmp-emb))
        (h-2h (%h-dev tmp-2h)) (h-qk (%h-dev tmp-qkv))
        (h-kk (%h-dev kv-k)) (h-kv (%h-dev kv-v)))
    ;; 0. concat(lo, md, hi -> fused-3h)
    (vector-set! dnodes c0
      (%mk-node (list (cons h-lo 'all) (cons h-md 'all) (cons h-hi 'all))
                (list (cons h-3h 'all))))
    ;; 1. mix / w-fc (fused-3h -> state-pool[0])
    (vector-set! dnodes (fx+ c0 1)
      (%mk-node (list (cons h-3h 'all))
                (list (cons h-sp 0))))
    ;; 2. embed (ro weight -> tmp-emb) — 100% DISJOINT from 0..1!
    (vector-set! dnodes (fx+ c0 2)
      (%mk-node '() (list (cons h-em 'all))))
    ;; 3. cat2 (state-pool[0], tmp-emb -> tmp-2h)
    (vector-set! dnodes (fx+ c0 3)
      (%mk-node (list (cons h-sp 0) (cons h-em 'all))
                (list (cons h-2h 'all))))
    (let ((c-kvw
            (cond
              (lowrank?
               (let ((h-z (%h-dev tmp-z)) (h-zn (%h-dev tmp-zn)))
                 (vector-set! dnodes (fx+ c0 4) (%mk-node (list (cons h-2h 'all)) (list (cons h-z 'all))))
                 (vector-set! dnodes (fx+ c0 5) (%mk-node (list (cons h-z 'all)) (list (cons h-zn 'all))))
                 (vector-set! dnodes (fx+ c0 6) (%mk-node (list (cons h-zn 'all)) (list (cons h-qk 'all))))
                 (fx+ c0 7)))
              (dir2h?
               (vector-set! dnodes (fx+ c0 4) (%mk-node (list (cons h-2h 'all)) (list (cons h-qk 'all))))
               (fx+ c0 5))
              (else
               (let ((h-h1 (%h-dev tmp-h1)) (h-hn (%h-dev tmp-hn1)))
                 (vector-set! dnodes (fx+ c0 4) (%mk-node (list (cons h-2h 'all)) (list (cons h-h1 'all))))
                 (vector-set! dnodes (fx+ c0 5)
                   (%mk-node (list (cons h-sp 0) (cons h-h1 'all))
                             (list (cons h-h1 'all) (cons h-hn 'all))))
                 (vector-set! dnodes (fx+ c0 6) (%mk-node (list (cons h-hn 'all)) (list (cons h-qk 'all))))
                 (fx+ c0 7))))))
      ;; kv-write (tmp-qkv -> kv-k[pos], kv-v[pos]) — disjoint per `pos`!
      (vector-set! dnodes c-kvw
        (%mk-node (list (cons h-qk 'all))
                  (list (cons h-kk pos) (cons h-kv pos))))
      (fx+ c-kvw 1))))

;; Compile multi-pair `%ground-kv-pairs!` tape via profitability-gated Concurrent-DAG.
;; Returns `(values out-tape out-nd nbars nsav conc?)`.
(def (eagle-compile-ground-dag-tape! eng (src-tape : :u8vector) (dnodes : :vector) (ci : :fixnum))
  (if (or (not (wavefront-inram-concurrent-dag-enabled?)) (fx<= ci 2))
    (values src-tape ci 0 0 #f)
    (let ((nv (make-vector ci #f)))
      (do ((k 0 (fx+ k 1))) ((fx>= k ci))
        (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node src-tape k))))
      (let-values (((du dnd _rpv nbars nsav conc?)
                    (dag-compile-adaptive-tape-with-patches! src-tape nv '#() 10)))
        (when (and eng conc?)
          (let ((b (%eagle-dag-box eng)))
            (vector-set! b 6 (fx+ (vector-ref b 6) 1))
            (vector-set! b 7 (fx+ (vector-ref b 7) nsav))))
        (values du dnd nbars nsav conc?)))))

;; Build GQA read/write access lists with exact `'prefix` + fixnum tree-slot disjointness.
(def (%gqa-kv-accesses (h-kk : :fixnum) (h-kv : :fixnum) (dst-kv : :fixnum)
                       (anc-packed : :fixnum) (n-anc : :fixnum))
  (let* ((anc-rds
           (let lp ((ai 0) (acc (list (cons h-kk 'prefix) (cons h-kv 'prefix))))
             (if (fx>= ai n-anc)
               acc
               (let ((sl (fx+ +eagle-draft-kv-max-seq+
                              (fxand (fxarithmetic-shift-right anc-packed (fx* ai 8)) 255))))
                 (lp (fx+ ai 1) (cons (cons h-kk sl) (cons (cons h-kv sl) acc)))))))
         (base-wrs (list (cons h-kk dst-kv) (cons h-kv dst-kv)))
         (wrs (if (fx< dst-kv +eagle-draft-kv-max-seq+)
                (cons (cons h-kk 'prefix) (cons (cons h-kv 'prefix) base-wrs))
                base-wrs)))
    (values anc-rds wrs)))

;; Record exact fixnum-slice DAG nodes for one EAGLE-3 rollout step starting at `c0`.
;; Returns `(values next-c row-off tok-off gqa-base)` where `row-off`/`tok-off` are `-1` if absent.
(def (eagle-record-rollout-step-dag!
       (dnodes : :vector) (c0 : :fixnum) (lowrank? : :boolean) (dir2h? : :boolean)
       (fuse-root? : :boolean) pick-idx (parent-slot : :fixnum) (dst-slot : :fixnum)
       (dst-kv : :fixnum) (anc-packed : :fixnum) (n-anc : :fixnum)
       (step-idx : :fixnum) (store-state? : :boolean)
       (lo : :fixnum) (md : :fixnum) (hi : :fixnum)
       (fused-3h : :fixnum) (state-pool : :fixnum) (cur-tok : :fixnum)
       (tmp-emb : :fixnum) (tmp-2h : :fixnum) (tmp-h1 : :fixnum) (tmp-hn1 : :fixnum)
       (tmp-z : :fixnum) (tmp-zn : :fixnum) (tmp-qkv : :fixnum)
       (tmp-attn : :fixnum) (tmp-ffn : :fixnum) (tmp-lmin : :fixnum)
       (kv-k : :fixnum) (kv-v : :fixnum) (frspec-ids : :fixnum) (logits-bid : :fixnum)
       (out-toks : :fixnum) (out-meta : :fixnum))
  (let* ((h-lo (%h-dev lo)) (h-md (%h-dev md)) (h-hi (%h-dev hi))
         (h-3h (%h-dev fused-3h)) (h-sp (%h-dev state-pool)) (h-ct (%h-dev cur-tok))
         (h-em (%h-dev tmp-emb)) (h-2h (%h-dev tmp-2h)) (h-h1 (%h-dev tmp-h1))
         (h-hn (%h-dev tmp-hn1)) (h-qk (%h-dev tmp-qkv)) (h-at (%h-dev tmp-attn))
         (h-ff (%h-dev tmp-ffn)) (h-lm (%h-dev tmp-lmin))
         (h-kk (%h-dev kv-k)) (h-kv (%h-dev kv-v)) (h-fr (%h-dev frspec-ids))
         (h-lg (%h-dev logits-bid)) (h-ot (%h-dev out-toks)) (h-om (%h-dev out-meta))
         (ci c0)
         (row-off -1)
         (tok-off -1))
    (when fuse-root?
      (set! row-off (fx+ (fx* ci +dev-disp-bytes+) 184))
      (vector-set! dnodes ci
        (%mk-node (list (cons h-lo 'all) (cons h-md 'all) (cons h-hi 'all))
                  (list (cons h-3h 'all))))
      (vector-set! dnodes (fx+ ci 1)
        (%mk-node (list (cons h-3h 'all))
                  (list (cons h-sp 0))))
      (set! ci (fx+ ci 2)))
    (if pick-idx
      (let ((pstep (fxquotient (:- pick-idx :fixnum) 4)))
        (vector-set! dnodes ci
          (%mk-node (list (cons h-ot pstep)) (list (cons h-ct 'all))))
        (vector-set! dnodes (fx+ ci 1)
          (%mk-node (list (cons h-ct 'all)) (list (cons h-em 'all))))
        (set! ci (fx+ ci 2)))
      (begin
        (set! tok-off (fx+ (fx* ci +dev-disp-bytes+) 176))
        (vector-set! dnodes ci
          (%mk-node '() (list (cons h-em 'all))))
        (set! ci (fx+ ci 1))))
    ;; cat2 (state-pool[parent-slot], tmp-emb -> tmp-2h)
    (vector-set! dnodes ci
      (%mk-node (list (cons h-sp parent-slot) (cons h-em 'all))
                (list (cons h-2h 'all))))
    (let-values (((kv-rds kv-wrs) (%gqa-kv-accesses h-kk h-kv dst-kv anc-packed n-anc)))
      (if lowrank?
        (let ((h-z (%h-dev tmp-z)) (h-zn (%h-dev tmp-zn))
              (gqa-base (fx* (fx+ ci 4) +dev-disp-bytes+)))
          (vector-set! dnodes (fx+ ci 1) (%mk-node (list (cons h-2h 'all)) (list (cons h-z 'all))))
          (vector-set! dnodes (fx+ ci 2) (%mk-node (list (cons h-z 'all)) (list (cons h-zn 'all))))
          (vector-set! dnodes (fx+ ci 3) (%mk-node (list (cons h-zn 'all)) (list (cons h-qk 'all))))
          (vector-set! dnodes (fx+ ci 4)
            (%mk-node (cons (cons h-qk 'all) kv-rds) (cons (cons h-at 'all) kv-wrs)))
          ;; w-o (`add=1` onto `tmp-z`)
          (vector-set! dnodes (fx+ ci 5)
            (%mk-node (list (cons h-at 'all) (cons h-z 'all)) (list (cons h-z 'all))))
          (vector-set! dnodes (fx+ ci 6) (%mk-node (list (cons h-z 'all)) (list (cons h-zn 'all))))
          (vector-set! dnodes (fx+ ci 7) (%mk-node (list (cons h-zn 'all)) (list (cons h-ff 'all))))
          ;; w-down (`add=1` onto `tmp-z`)
          (vector-set! dnodes (fx+ ci 8)
            (%mk-node (list (cons h-ff 'all) (cons h-z 'all)) (list (cons h-z 'all))))
          (vector-set! dnodes (fx+ ci 9) (%mk-node (list (cons h-z 'all)) (list (cons h-zn 'all))))
          (vector-set! dnodes (fx+ ci 10) (%mk-node (list (cons h-zn 'all)) (list (cons h-h1 'all))))
          ;; res-norm (`state-pool[parent] + tmp-h1 -> tmp-h1, tmp-lmin`)
          (vector-set! dnodes (fx+ ci 11)
            (%mk-node (list (cons h-sp parent-slot) (cons h-h1 'all))
                      (list (cons h-h1 'all) (cons h-lm 'all))))
          (let ((c-lm (if store-state?
                        (begin
                          (vector-set! dnodes (fx+ ci 12)
                            (%mk-node (list (cons h-h1 'all))
                                      (list (cons h-sp dst-slot) (cons h-lm 'all))))
                          (fx+ ci 13))
                        (fx+ ci 12))))
            (vector-set! dnodes c-lm
              (%mk-node (list (cons h-lm 'all) (cons h-fr 'all)) (list (cons h-lg 'all))))
            (vector-set! dnodes (fx+ c-lm 1)
              (%mk-node (list (cons h-lg 'all) (cons h-fr 'all))
                        (list (cons h-ot step-idx) (cons h-om step-idx))))
            (values (fx+ c-lm 2) row-off tok-off gqa-base)))
        ;; Full-rank (`dir2h?` or `in_proj`)
        (let ((cg (if dir2h?
                    (begin
                      (vector-set! dnodes (fx+ ci 1)
                        (%mk-node (list (cons h-2h 'all)) (list (cons h-qk 'all))))
                      (fx+ ci 2))
                    (begin
                      (vector-set! dnodes (fx+ ci 1)
                        (%mk-node (list (cons h-2h 'all)) (list (cons h-h1 'all))))
                      (vector-set! dnodes (fx+ ci 2)
                        (%mk-node (list (cons h-sp parent-slot) (cons h-h1 'all))
                                  (list (cons h-h1 'all) (cons h-hn 'all))))
                      (vector-set! dnodes (fx+ ci 3)
                        (%mk-node (list (cons h-hn 'all)) (list (cons h-qk 'all))))
                      (fx+ ci 4)))))
          (let ((gqa-base (fx* cg +dev-disp-bytes+)))
            (vector-set! dnodes cg
              (%mk-node (cons (cons h-qk 'all) kv-rds) (cons (cons h-at 'all) kv-wrs)))
            (vector-set! dnodes (fx+ cg 1)
              (%mk-node (if dir2h? (list (cons h-at 'all)) (list (cons h-at 'all) (cons h-h1 'all)))
                        (list (cons h-h1 'all))))
            (if dir2h?
              (vector-set! dnodes (fx+ cg 2)
                (%mk-node (list (cons h-sp parent-slot) (cons h-h1 'all))
                          (list (cons h-h1 'all) (cons h-hn 'all))))
              (vector-set! dnodes (fx+ cg 2)
                (%mk-node (list (cons h-h1 'all)) (list (cons h-hn 'all)))))
            (vector-set! dnodes (fx+ cg 3) (%mk-node (list (cons h-hn 'all)) (list (cons h-ff 'all))))
            (vector-set! dnodes (fx+ cg 4)
              (%mk-node (list (cons h-ff 'all) (cons h-h1 'all)) (list (cons h-h1 'all))))
            (vector-set! dnodes (fx+ cg 5)
              (%mk-node (list (cons h-h1 'all))
                        (list (cons h-sp dst-slot) (cons h-lm 'all))))
            (vector-set! dnodes (fx+ cg 6)
              (%mk-node (list (cons h-lm 'all) (cons h-fr 'all)) (list (cons h-lg 'all))))
            (vector-set! dnodes (fx+ cg 7)
              (%mk-node (list (cons h-lg 'all) (cons h-fr 'all))
                        (list (cons h-ot step-idx) (cons h-om step-idx))))
            (values (fx+ cg 8) row-off tok-off gqa-base)))))))

;; Compile a rollout tape with exact patch-offset remapping via profitability-gated Concurrent-DAG.
;; Returns `(values out-tape out-nd remapped-patch-vec nbars nsav conc?)`.
(def (eagle-compile-rollout-dag-tape!
       (src-tape : :u8vector) (dnodes : :vector) (ci : :fixnum) (patch-offs : :vector)
       (enable-dag? : :boolean := #t))
  (if (or (not enable-dag?) (fx<= ci 2))
    (let* ((nb (fx* ci +dev-disp-bytes+))
           (cp (make-u8vector (fxmax +dev-disp-bytes+ nb) 0)))
      (when (fx> nb 0) (subu8vector-move! src-tape 0 nb cp 0))
      (values cp ci patch-offs 0 0 #f))
    (let ((nv (make-vector ci #f)))
      (do ((k 0 (fx+ k 1))) ((fx>= k ci))
        (vector-set! nv k (or (vector-ref dnodes k) (dag-extract-conservative-node src-tape k))))
      (dag-compile-adaptive-tape-with-patches! src-tape nv patch-offs 10))))

;; Patch wave-varying immediates (`row`, `anchor-tok`, per-step `pref-len`, `dst-kv`, `rpos`)
;; in-place on a cached rollout tape in `O(n-steps)` (`~0.005 ms`, zero allocations).
(def (%patch-rollout-tape! (u : :u8vector) (poffs : :vector) (n-steps : :fixnum)
                           (row : :fixnum) (anchor-tok : :fixnum)
                           (draft-kv-len : :fixnum) (has-d0? : :boolean)
                           (plan : :vector)) => :void
  (let* ((ulen (u8vector-length u))
         (put! (lambda (off val)
                (when (and (fx>= off 0) (fx<= (fx+ off 4) ulen))
                  (u8-put-u32-le! u off val)))))
    (put! (:- (vector-ref poffs 0) :fixnum) row)
    (put! (:- (vector-ref poffs 1) :fixnum) anchor-tok)
    ;; Step 0 (root): `pref-len = draft-kv-len`, `dst-kv = (if has-d0? draft-kv-len (max-seq + 1))`, `rpos = draft-kv-len`
    (let ((dst0 (if has-d0? draft-kv-len (fx+ +eagle-draft-kv-max-seq+ (fxmodulo 1 +eagle-draft-kv-tree-slots+)))))
      (put! (:- (vector-ref poffs 2) :fixnum) draft-kv-len)
      (put! (:- (vector-ref poffs 3) :fixnum) dst0)
      (put! (:- (vector-ref poffs 4) :fixnum) draft-kv-len))
    (let ((pref1 (fxmin +eagle-draft-kv-max-seq+ (fx+ draft-kv-len (if has-d0? 1 0)))))
      (do ((si 1 (fx+ si 1))) ((fx>= si n-steps))
        (let* ((sp    (vector-ref plan (fx- si 1)))
               (dsl   (:- (vector-ref sp 2) :fixnum))
               (nanc  (:- (vector-ref sp 4) :fixnum))
               (dstk  (fx+ +eagle-draft-kv-max-seq+ (fxmodulo dsl +eagle-draft-kv-tree-slots+)))
               (rpos  (fx+ pref1 nanc))
               (base  (fx+ 2 (fx* si 3))))
          (put! (:- (vector-ref poffs base) :fixnum) pref1)
          (put! (:- (vector-ref poffs (fx+ base 1)) :fixnum) dstk)
          (put! (:- (vector-ref poffs (fx+ base 2)) :fixnum) rpos)))))
  (void))

;; Pack & record all `n-steps` of an EAGLE-3 tree rollout plan, returning
;; `(values raw-tape dnodes ci patch-offs)` for `eagle-rollout-cache-get-or-compile!`.
(def (eagle-pack-and-compile-rollout!
       (tape : :u8vector) (plan : :vector) (n-steps : :fixnum)
       (anchor-tok : :fixnum) (draft-kv-len : :fixnum) (has-d0? : :boolean)
       (lr? : :boolean) (dir2h? : :boolean)
       (lo : :fixnum) (md : :fixnum) (hi : :fixnum)
       (fused-3h : :fixnum) (state-pool : :fixnum) (cur-tok : :fixnum)
       (tmp-emb : :fixnum) (tmp-2h : :fixnum) (tmp-h1 : :fixnum) (tmp-hn1 : :fixnum)
       (tmp-z : :fixnum) (tmp-zn : :fixnum) (tmp-qkv : :fixnum)
       (tmp-attn : :fixnum) (tmp-ffn : :fixnum) (tmp-lmin : :fixnum)
       (kv-k : :fixnum) (kv-v : :fixnum) (frspec-ids : :fixnum) (logits-bid : :fixnum)
       (out-toks : :fixnum) (out-meta : :fixnum)
       (pack-step-fn : :procedure))
  (let* ((cap-d  (fxquotient (u8vector-length tape) +dev-disp-bytes+))
         (dnodes (make-vector cap-d #f))
         (poffs  (make-vector (fx+ 2 (fx* n-steps 3)) -1))
         (dst0   (if has-d0? draft-kv-len
                   (fx+ +eagle-draft-kv-max-seq+ (fxmodulo 1 +eagle-draft-kv-tree-slots+))))
         (ci0    (pack-step-fn tape 0 anchor-tok #f 0 1 #t #f 1.0 #xFFFFFFFF 0 0 #t)))
    (let-values (((_nc0 roff toff gbase0)
                  (eagle-record-rollout-step-dag!
                    dnodes 0 lr? dir2h? #t #f 0 1 dst0 #xFFFFFFFF 0 0 #t
                    lo md hi fused-3h state-pool cur-tok
                    tmp-emb tmp-2h tmp-h1 tmp-hn1 tmp-z tmp-zn tmp-qkv tmp-attn tmp-ffn tmp-lmin
                    kv-k kv-v frspec-ids logits-bid out-toks out-meta)))
      (vector-set! poffs 0 roff)
      (vector-set! poffs 1 toff)
      (vector-set! poffs 2 (fx+ gbase0 180))
      (vector-set! poffs 3 (fx+ gbase0 184))
      (vector-set! poffs 4 (fx+ gbase0 188)))
    (let ((ci ci0))
      (do ((si 1 (fx+ si 1))) ((fx>= si n-steps))
        (let* ((sp    (vector-ref plan (fx- si 1)))
               (pidx  (vector-ref sp 0))
               (psl   (vector-ref sp 1))
               (dsl   (vector-ref sp 2))
               (ancp  (vector-ref sp 3))
               (nanc  (vector-ref sp 4))
               (st?   (if (fx> (vector-length sp) 8) (vector-ref sp 8) #t))
               (dstk  (fx+ +eagle-draft-kv-max-seq+ (fxmodulo dsl +eagle-draft-kv-tree-slots+)))
               (c-nxt (pack-step-fn tape ci 0 pidx psl dsl #f has-d0? 1.0 ancp nanc si st?)))
          (let-values (((_nc _ro _to gbase)
                        (eagle-record-rollout-step-dag!
                          dnodes ci lr? dir2h? #f pidx psl dsl dstk ancp nanc si st?
                          lo md hi fused-3h state-pool cur-tok
                          tmp-emb tmp-2h tmp-h1 tmp-hn1 tmp-z tmp-zn tmp-qkv tmp-attn tmp-ffn tmp-lmin
                          kv-k kv-v frspec-ids logits-bid out-toks out-meta)))
            (let ((pb (fx+ 2 (fx* si 3))))
              (vector-set! poffs pb (fx+ gbase 180))
              (vector-set! poffs (fx+ pb 1) (fx+ gbase 184))
              (vector-set! poffs (fx+ pb 2) (fx+ gbase 188))))
          (set! ci c-nxt)))
      (values tape dnodes ci poffs))))

;; Lookup or compile+cache a multi-step EAGLE-3 rollout tape for `(plan, ckey)`.
;; On HIT, patches `(row, anchor-tok, draft-kv-len)` in-place in `O(n-steps)` (`0` allocs).
;; `pack-fn` is called only on MISS: `(pack-fn)` -> `(values raw-tape dnodes ci patch-offs)`.
;; Returns `(values sub-tape sub-nd conc? hit?)`.
(def (eagle-rollout-cache-get-or-compile!
       eng ckey (plan : :vector) (n-steps : :fixnum)
       (row : :fixnum) (anchor-tok : :fixnum) (draft-kv-len : :fixnum) (has-d0? : :boolean)
       (pack-fn : :procedure))
  (let* ((box (%eagle-dag-box eng))
         (ht  (vector-ref box 0))
         (ent (hash-get ht ckey)))
    (if ent
      (let ((u (:- (vector-ref ent 0) :u8vector)))
        (%patch-rollout-tape! u (:- (vector-ref ent 2) :vector) n-steps row anchor-tok draft-kv-len has-d0? plan)
        (vector-set! box 1 (fx+ (vector-ref box 1) 1))
        (values u (:- (vector-ref ent 1) :fixnum) (vector-ref ent 3) #t))
      (let-values (((raw-u8 dnodes ci poffs) (pack-fn)))
        (let-values (((du dnd rpoffs nbars nsav conc?)
                      (eagle-compile-rollout-dag-tape!
                        raw-u8 dnodes ci poffs (wavefront-inram-concurrent-dag-enabled?))))
          (vector-set! box 2 (fx+ (vector-ref box 2) 1))
          (when conc?
            (vector-set! box 3 (fx+ (vector-ref box 3) 1))
            (vector-set! box 4 (fx+ (vector-ref box 4) nbars))
            (vector-set! box 5 (fx+ (vector-ref box 5) nsav)))
          (hash-put! ht ckey (vector du dnd rpoffs conc?))
          (values du dnd conc? #f))))))
