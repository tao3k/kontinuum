;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Complete 23-Opcode Exact Coffman-Bernstein DAG Node Descriptor &
;;; Universal Profitability-Gated Concurrent-DAG Tape Compiler
;;; (`runtime/wavefront/graph-tape-dag.ss`).
;;;
;;; ZERO Metal/CUDA/C-FFI imports: runs purely over 256B POD dispatch tapes
;;; and compiled dyadic templates (`compiled-tape-template`).

(declare (block) (standard-bindings) (extended-bindings))

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops u8-ref-u32-le)
        (only-in :tao3k/kontinuum/std/algorithms/concurrent-tape-dag
                 make-dag-access dag-access? dag-access-buf-id dag-access-region
                 make-dag-node dag-node? dag-node-reads dag-node-writes dag-node-hard-fence?
                 dag-mutable-device-handle?
                 dag-extract-conservative-node
                 dag-compile-segmented-concurrent-template!)
        (only-in :tao3k/kontinuum/runtime/concurrency/ws-steal-pool
                 default-ws-pool-for-each-range!)
        "unified-wave-compiler.ss"
        "graph-tape-core.ss")

(export
  *graph-tape-enable-concurrent-dag*
  %record-op-dag-nodes!
  %record-oopp-tg-dag-node!
  %record-oopp-rmsnorm-override-dag-node!
  %record-oopp-conservative-range-dag-nodes!
  graph-tape-compile-stitched-concurrent-tape!
  graph-tape-compile-oopp-concurrent-tape!
  graph-tape-resolve-concurrent-tape!
  graph-tape-clone-template-with-dag!
  graph-tape-dag-stats
  graph-tape-dag-reset-stats!)

(def *graph-tape-enable-concurrent-dag* (make-parameter #t))

(defstruct dag-conc-stats
  ((conc-hits        : :fixnum)
   (conc-compiles    : :fixnum)
   (conc-adopted     : :fixnum)
   (serial-fallbacks : :fixnum)
   (barriers-emitted : :fixnum)
   (barriers-saved   : :fixnum))
  transparent: #t
  final: #t
  id: tao3k/kontinuum#dag-conc-stats)

(def +graph-tape-dag-stats+ (make-concurrent-table 16 eq? eq?-hash))

(def (%dag-stats-for (enc : graph-tape-encoder)) => dag-conc-stats
  (or (concurrent-table-ref +graph-tape-dag-stats+ enc #f)
      (let ((st (make-dag-conc-stats 0 0 0 0 0 0)))
        (concurrent-table-set! +graph-tape-dag-stats+ enc st)
        st)))

(def (graph-tape-dag-stats (enc : graph-tape-encoder)) => :list
  (using (s (%dag-stats-for enc) :- dag-conc-stats)
    `((conc-hits        . ,s.conc-hits)
      (conc-compiles    . ,s.conc-compiles)
      (conc-adopted     . ,s.conc-adopted)
      (serial-fallbacks . ,s.serial-fallbacks)
      (barriers-emitted . ,s.barriers-emitted)
      (barriers-saved   . ,s.barriers-saved))))

(def (graph-tape-dag-reset-stats! (enc : graph-tape-encoder)) => :void
  (using (s (%dag-stats-for enc) :- dag-conc-stats)
    (set! s.conc-hits 0)
    (set! s.conc-compiles 0)
    (set! s.conc-adopted 0)
    (set! s.serial-fallbacks 0)
    (set! s.barriers-emitted 0)
    (set! s.barriers-saved 0))
  (void))

(def (%dag-acc-list enc hs)
  (let lp ((xs hs) (out '()))
    (if (null? xs)
      out
      (let ((h (%ple-remap-handle enc (car xs))))
        (lp (cdr xs)
            (if (dag-mutable-device-handle? h)
              (cons (make-dag-access h 'all) out)
              out))))))

(def (%rec-buf-handles (u : :u8vector) (rec-idx : :fixnum))
  (def base (fxarithmetic-shift-left rec-idx 8))
  (def nb   (fxmin 12 (##u8vector-ref u (fx+ base 40))))
  (let lp ((j 0) (acc '()))
    (if (fx>= j nb) (reverse acc)
      (lp (fx+ j 1) (cons (u8-ref-u32-le u (fx+ base (fx+ 44 (fx* j 4)))) acc)))))

(def (%rec-kind (u : :u8vector) (rec-idx : :fixnum)) => :fixnum
  (u8-ref-u32-le u (fxarithmetic-shift-left rec-idx 8)))

(def (%set-node! (enc : graph-tape-encoder) (r : :fixnum) rds wrs (fence? : :boolean := #f)) => :void
  (graph-tape-dag-set-node! enc r
    (if fence?
      (make-dag-node '() '() #t)
      (make-dag-node (%dag-acc-list enc rds) (%dag-acc-list enc wrs) #f)))
  (void))

;; Record exact Coffman-Bernstein `(reads, writes, hard-fence?)` DAG descriptors
;; across ALL 23 opcodes `[r0 .. r1)` of graph op `op` (`r1-post` includes any
;; post-op-hook). Unknown shapes fall back fail-closed to `dag-extract-conservative-node`.
(def (%record-op-dag-nodes! (enc : graph-tape-encoder) (op : :u32vector)
                            (r0 : :fixnum) (r1 : :fixnum) (r1-post : :fixnum) (rw-n : :fixnum))
  (def u   (graph-tape-encoder-tape-u8 enc))
  (def k0  (u32vector-ref op 0))
  (def b0  (%h-scratch (u32vector-ref op 1)))
  (def b1  (%h-scratch (u32vector-ref op 2)))
  (def b2  (%h-scratch (u32vector-ref op 3)))
  (def b3  (%h-scratch (u32vector-ref op 4)))
  (def b4  (%h-scratch (u32vector-ref op 5)))
  (def b5  (%h-scratch (u32vector-ref op 6)))
  (def u2  (u32vector-ref op 27))
  (def cnt (fx- r1 r0))
  (cond
    ((fx<= cnt 0) (void))
    ;; `0 (EMBED)`
    ((and (fx= k0 0) (fx= cnt 1))
     (%set-node! enc r0 (list (%rt-slot enc 0)) (list b0)))
    ;; `1 (RMSNORM)` — single op OR fused `rmsnorm-merge` (`rw-n == 2`) / `rmsnorm-merge-rmsnorm` (`rw-n == 3`)
    ((and (fx= k0 1) (or (fx= rw-n 2) (fx= rw-n 3)) (fx= cnt 1))
     (%set-node! enc r0 '() '() #t))
    ((and (fx= k0 1) (fx= cnt 1))
     (%set-node! enc r0 (list b0) (list b1)))
    ;; `2 (RMSNORM_ADD)` — single op, fused `rmsnorm-add-rmsnorm` (`rw-n == 2` -> layer fence),
    ;; OR fused 4-op/3-op `rmsnorm-add-router-tri` (`rw-n in {3, 4}`, `cnt == 3`):
    ;; exact non-fence Coffman-Bernstein descriptors unlock `router_proj ∥ Dense GLU_LINEAR`,
    ;; `router_sel ∥ Dense LINEAR(down)`, and `MOE_GU ∥ Dense RMSNORM(b-yd)` across every layer!
    ((and (fx= k0 2) (or (fx= rw-n 3) (fx= rw-n 4)) (fx= cnt 3))
     (let* ((mtmp (%rt-slot enc 3))
            (h0   (%rec-buf-handles u r0))
            (w0s  (if (fx>= (length h0) 9)
                    (list (list-ref h0 2) (list-ref h0 6) (list-ref h0 7) (list-ref h0 8))
                    (list b1 mtmp)))
            (h1   (%rec-buf-handles u (fx+ r0 1)))
            (b3r  (if (fx>= (length h1) 5) (list-ref h1 4) +gpu-buf-none+))
            (h2   (%rec-buf-handles u (fx+ r0 2)))
            (w2s  (if (pair? h2) (cdr h2) '())))
       (%set-node! enc r0 (list b0 b1) w0s)
       (%set-node! enc (fx+ r0 1) (list mtmp) (list mtmp b3r))
       (%set-node! enc (fx+ r0 2) (list mtmp) w2s)))
    ((and (fx= k0 2) (fx= rw-n 2) (fx= cnt 1))
     (%set-node! enc r0 '() '() #t))
    ((and (fx= k0 2) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1) (list b1)))
    ;; `3 (MERGE_NORM_SCALE)` — layer-end residual join acts as clean block boundary
    ((fx= k0 3)
     (do ((r r0 (fx+ r 1))) ((fx>= r r1)) (%set-node! enc r '() '() #t)))
    ;; `4 (LINEAR)` — single op OR zero-copy `linear-pair-concat-b1` (`rw-n == 3`, `cnt == 2`)
    ;; Disjoint `'cold` / `'hot` region writes on `dst` allow both linear slices to execute
    ;; concurrently in 1 barrier-free wave while serializing any downstream `'all` reader of `dst`!
    ((and (fx= k0 4) (fx= rw-n 3) (fx= cnt 2))
     (let* ((h0  (%rec-buf-handles u r0))
            (dst (if (fx>= (length h0) 3) (caddr h0) +gpu-buf-none+))
            (rds (%dag-acc-list enc (list b0))))
       (if (dag-mutable-device-handle? dst)
         (begin
           (graph-tape-dag-set-node! enc r0 (make-dag-node rds (list (make-dag-access dst 'cold)) #f))
           (graph-tape-dag-set-node! enc (fx+ r0 1) (make-dag-node rds (list (make-dag-access dst 'hot)) #f)))
         (begin
           (graph-tape-dag-set-node! enc r0 (dag-extract-conservative-node u r0))
           (graph-tape-dag-set-node! enc (fx+ r0 1) (dag-extract-conservative-node u (fx+ r0 1)))))))
    ((and (fx= k0 4) (fx= cnt 1))
     (let* ((hs   (%rec-buf-handles u r0))
            (xtra (if (fx> (length hs) 3) (list (cadddr hs)) '()))
            (rds  (append (if (fx= u2 0) (list b0) (list b0 b1)) xtra)))
       (%set-node! enc r0 rds (list b1))))
    ;; `5 (GLU_LINEAR)` — unlocks `dense_glu ∥ router_proj` and `shexp_glu ∥ moe`
    ((and (fx= k0 5) (fx= cnt 1))
     (let* ((hs   (%rec-buf-handles u r0))
            (xtra (if (fx> (length hs) 4) (list (list-ref hs 4)) '())))
       (%set-node! enc r0 (list b0) (cons b1 xtra))))
    ;; `6 (QKV_PREP)`
    ((and (fx= k0 6) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 b2 (%rt-slot enc 1) (%rt-slot enc 8)) (list b0 b3 b4)))
    ;; `7 (GQA_ATTN)`
    ((and (fx= k0 7) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 b2 (%rt-slot enc 1)) (list b3)))
    ;; `8 (ROUTER_TOPK)` — standard 2/3-rec OR fused `router-dual-norm`/`router-tri-norm`
    ((and (fx= k0 8) (fx>= cnt 2) (fx<= cnt 3))
     (let ((mtmp (%rt-slot enc 3)))
       (cond
         ((fx= cnt 3)
          (let* ((h0  (%rec-buf-handles u r0))
                 (w0s (if (pair? h0) (cdr h0) '()))
                 (h2  (%rec-buf-handles u (fx+ r0 2)))
                 (w2s (if (pair? h2) (cdr h2) (list b1 b2))))
            (%set-node! enc r0 (list b0) w0s)
            (%set-node! enc (fx+ r0 1) (list mtmp) (list mtmp b3))
            (%set-node! enc (fx+ r0 2) (list mtmp) w2s)))
         (else
          (let* ((h1  (%rec-buf-handles u (fx+ r0 1)))
                 (w1s (if (pair? h1) (cdr h1) (list b1 b2))))
            (%set-node! enc r0 (list b0) (list mtmp b3))
            (%set-node! enc (fx+ r0 1) (list mtmp) w1s))))))
    ;; `9 (MOE_GU)` — direct 1-rec OR bucketed indirect (`b0` is strictly read-only!)
    ((and (fx= k0 9) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1) (list b2)))
    ((and (fx= k0 9) (fx>= cnt 2))
     (let ((bkt (%rt-slot enc 2))
           (rt8 (%rt-slot enc 8)))
       (do ((r r0 (fx+ r 1))) ((fx>= r r1))
         (let ((rk (%rec-kind u r)))
           (if (fx= rk 2)
             ;; Indirect GU dispatch: reads `b0`, `bkt`; writes `b2` (+ optional `rt8`)
             (let* ((hs   (%rec-buf-handles u r))
                    (has8 (and (dag-mutable-device-handle? rt8) (member rt8 hs))))
               (%set-node! enc r (list b0 bkt) (if has8 (list b2 rt8) (list b2))))
             (graph-tape-dag-set-node! enc r (dag-extract-conservative-node u r)))))))
    ;; `10 (MOE_DOWN_ACC)` — direct 1-rec OR indirect + reduce
    ((and (fx= k0 10) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 b2) (list b3)))
    ((and (fx= k0 10) (fx>= cnt 2))
     (let ((bkt  (%rt-slot enc 2))
           (mtmp (%rt-slot enc 3))
           (rt8  (%rt-slot enc 8))
           (last-r (fx- r1 1)))
       (do ((r r0 (fx+ r 1))) ((fx>= r r1))
         (cond
           ((fx= (%rec-kind u r) 2)
            (let* ((hs   (%rec-buf-handles u r))
                   (has8 (and (dag-mutable-device-handle? rt8) (member rt8 hs))))
              (%set-node! enc r (if has8 (list b0 bkt rt8) (list b0 bkt)) (list mtmp))))
           ((fx= r last-r)
            (%set-node! enc r (list mtmp b2) (list b3)))
           (else
            (graph-tape-dag-set-node! enc r (dag-extract-conservative-node u r)))))))
    ;; `11 (SHEXP_DOWN_ADD)` — `b0`, `b1` strictly read-only, `b2` accumulated in-place
    ((and (fx= k0 11) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 b2) (list b2)))
    ;; `12 (HC_GROUP_RMSNORM)` — `b0` strictly read-only, `b1` written
    ((and (fx= k0 12) (fx= cnt 1))
     (%set-node! enc r0 (list b0) (list b1)))
    ;; `13 (HC_DOWN_INJECT)` — `b0` (`hh`) const, `b1` (`act`) & `b2` (`alpha`) written
    ((and (fx= k0 13) (fx= cnt 1))
     (%set-node! enc r0 (list b0) (list b1 b2)))
    ;; `14 (HC_UP_MIX)` — `b0` (`act`), `b1` (`hh`) const, `b2` (`x`) written
    ((and (fx= k0 14) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1) (list b2)))
    ;; `15 (HC_POST_INJECT)` — mid-layer fused `hc-post-norm` (`rw-n == 2`) stays a clean
    ;; per-layer hard-fence boundary (`0` lost parallelism, O(1) block size); end-of-layer
    ;; single-op `HC_POST_INJECT` (`rw-n == 0`) uses exact non-fence Coffman-Bernstein R/W
    ;; sets so next-layer `ple_key ∥ ple_value` execute concurrently with `HC_POST_INJECT`!
    ((and (fx= k0 15) (fx= rw-n 0) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 b2) (list b0)))
    ((fx= k0 15)
     (do ((r r0 (fx+ r 1))) ((fx>= r r1)) (%set-node! enc r '() '() #t)))
    ;; `16 (PLE_GATE_CONV)` — 1-rec fused (`B < 32`, including Pattern 4b `ple-conv-hc-norm`
    ;; `rw-n == 2` writing `hh`, and MIMO banked rewriter `rw-n == 1` writing banked `bh` at slot 7)
    ;; OR 3-rec prefill (`B >= 32`: `prep`, `fir`, `commit`), where `hist_commit` writes `conv_hist`
    ;; disjoint from `HC_GROUP_RMSNORM(h4 -> hh)` so both execute concurrently in `Concurrent-DAG`!
    ((and (fx= k0 16) (fx= rw-n 2) (fx= cnt 1))
     (let* ((h0 (%rec-buf-handles u r0))
            (hh (if (fx>= (length h0) 10) (list-ref h0 9) +gpu-buf-none+)))
       (%set-node! enc r0 (list b0 b1 b2 b3) (list b0 b3 hh))))
    ((and (fx= k0 16) (fx= rw-n 1) (fx= cnt 1))
     (let* ((h0 (%rec-buf-handles u r0))
            (st (if (fx>= (length h0) 8) (list-ref h0 7) b3))
            (tm (if (fx>= (length h0) 9) (list-ref h0 8) +gpu-buf-none+)))
       (%set-node! enc r0 (list b0 b1 b2 st tm) (list b0 st))))
    ((and (fx= k0 16) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 b2 b3) (list b0 b3)))
    ((and (fx= k0 16) (fx= cnt 3))
     (%set-node! enc r0           (list b0 b1 b2) (list b0 b1))
     (%set-node! enc (fx+ r0 1)   (list b0 b1 b3) (list b0))
     (%set-node! enc (fx+ r0 2)   (list b1 b3)    (list b3)))
    ;; `17 (GDN_CONV_SILU)` — single, fused `gdn-conv-l2` (`rw-n == 2`), or MIMO banked (`rw-n == 1`)
    ((and (fx= k0 17) (fx= rw-n 1) (fx= cnt 1))
     (let* ((h0 (%rec-buf-handles u r0))
            (st (if (fx>= (length h0) 2) (list-ref h0 1) b1)))
       (%set-node! enc r0 (list b0 st (%rt-slot enc 1)) (list b0 st))))
    ((and (fx= k0 17) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 (%rt-slot enc 1)) (list b0 b1)))
    ;; `18 (GDN_L2NORM_QK)`
    ((and (fx= k0 18) (fx= cnt 1))
     (%set-node! enc r0 (list b0) (list b0)))
    ;; `19 (GDN_RECURRENCE)` — 1-rec (standard or MIMO banked `rw-n == 1`) OR 2-rec (`c16`/`wide` + `mg_gdn_rmsnorm_gate_b`)
    ((and (fx= k0 19) (fx= rw-n 1) (fx= cnt 1))
     (let* ((h0 (%rec-buf-handles u r0))
            (st (if (fx>= (length h0) 6) (list-ref h0 5) b2)))
       (%set-node! enc r0 (list b0 b1 st (%rt-slot enc 1)) (list st b3))))
    ((and (fx= k0 19) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1 b2 (%rt-slot enc 1)) (list b2 b3)))
    ((and (fx= k0 19) (fx= cnt 2))
     (%set-node! enc r0         (list b0 b1 b2 (%rt-slot enc 1)) (list b0 b2 b3))
     (%set-node! enc (fx+ r0 1) (list b0)                        (list b3)))
    ;; `20 (LM_HEAD_ARGMAX)` — 2-rec (`proj` + `argmax_reduce`)
    ((and (fx= k0 20) (fx= cnt 2))
     (let* ((hs  (%rec-buf-handles u r0))
            (rds (cons b0 (filter (lambda (h)
                                    (and (dag-mutable-device-handle? h)
                                         (not (fx= h b1)) (not (fx= h b2)) (not (fx= h b3))))
                                  hs))))
       (%set-node! enc r0         rds          (list b1 b2 b3))
       (%set-node! enc (fx+ r0 1) (list b2 b3) (list b4 b5))))
    ;; `21 (RESIDUAL_ADD)` — single op OR fused `residual-add-rmsnorm` (`rw-n == 2` -> layer fence)
    ((and (fx= k0 21) (fx= rw-n 2) (fx= cnt 1))
     (%set-node! enc r0 '() '() #t))
    ((and (fx= k0 21) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1) (list b0)))
    ;; `22 (BROADCAST_CONCAT)` — single op OR 3-op fused `gdn-concat-conv-l2` (`rw-n == 3`)
    ;; Unlocks `concat(beta,alpha) ∥ gdn_concat_conv_l2` and `concat(qkv,gate) ∥ concat(beta,alpha)`!
    ((and (fx= k0 22) (fx= rw-n 3) (fx= cnt 1))
     (let* ((hs  (%rec-buf-handles u r0))
            (st  (if (fx>= (length hs) 4) (list-ref hs 3) +gpu-buf-none+))
            (tm  (if (fx>= (length hs) 6) (list-ref hs 5) +gpu-buf-none+)))
       (%set-node! enc r0 (list b0 b1 st tm) (list b2 st))))
    ((and (fx= k0 22) (fx= cnt 1))
     (%set-node! enc r0 (list b0 b1) (list b2)))
    (else
     (do ((r r0 (fx+ r 1))) ((fx>= r r1))
       (graph-tape-dag-set-node! enc r (dag-extract-conservative-node u r)))))
  ;; Any extra records emitted by `post-op-hook` get conservative fail-closed R/W sets.
  (do ((r r1 (fx+ r 1))) ((fx>= r r1-post))
    (graph-tape-dag-set-node! enc r (dag-extract-conservative-node u r))))

;; Exact Coffman-Bernstein DAG node recording for custom OOPP pyramidal prefill TGs.
;; Unknown custom kernels fall back fail-closed to `dag-extract-conservative-node`.
(def (%record-oopp-tg-dag-node! (enc : graph-tape-encoder) (rec-idx : :fixnum)
                                (fn-name : :string) (bufs : :list)) => :void
  (def (slot-h idx)
    (let lp ((xs bufs))
      (cond ((null? xs) +gpu-buf-none+)
            ((fx= (caar xs) idx) (cadar xs))
            (else (lp (cdr xs))))))
  (cond
    ((string=? fn-name "mg_oopp_pyramid_rank_b")
     (let ((rt (slot-h 0))) (%set-node! enc rec-idx (list rt) (list rt))))
    ((string=? fn-name "mg_oopp_compact_rows_b")
     (%set-node! enc rec-idx (list (slot-h 0) (slot-h 2)) (list (slot-h 1))))
    ((string=? fn-name "mg_oopp_copy_rows_b")
     (%set-node! enc rec-idx (list (slot-h 0)) (list (slot-h 1))))
    ((string=? fn-name "mg_conv_novelty_eval_b")
     (%set-node! enc rec-idx (list (slot-h 0) (slot-h 1)) (list (slot-h 2))))
    ((string=? fn-name "mg_oopp_scatter_add_rows_b")
     (let ((bx (slot-h 0)))
       (%set-node! enc rec-idx (list bx (slot-h 1) (slot-h 2)) (list bx))))
    (else
     (graph-tape-dag-set-node! enc rec-idx
       (dag-extract-conservative-node (graph-tape-encoder-tape-u8 enc) rec-idx))))
  (void))

(def (%record-oopp-rmsnorm-override-dag-node! (enc : graph-tape-encoder) (rec-idx : :fixnum)
                                              (src-h : :fixnum) (dst-h : :fixnum)) => :void
  (%set-node! enc rec-idx (list src-h) (list dst-h)))

(def (%record-oopp-conservative-range-dag-nodes! (enc : graph-tape-encoder)
                                                 (r0 : :fixnum) (r1 : :fixnum)) => :void
  (def u (graph-tape-encoder-tape-u8 enc))
  (do ((r r0 (fx+ r 1))) ((fx>= r r1))
    (graph-tape-dag-set-node! enc r (dag-extract-conservative-node u r)))
  (void))

(def +oopp-dag-empty-u32+ (make-u32vector 0))

;; Shared Gambit SMP `ws-steal-pool` parallel mapper for multi-layer DAG block
;; compilation (`nd >= 48`): eliminates single-threaded cold DAG compile stalls
;; across both stitched superblocks and cached full-graph templates.
(def (%dag-ws-par-mapper (nd : :fixnum))
  (and (fx>= nd 48)
       (lambda (fn items)
         (let* ((v   (list->vector items))
                (m   (vector-length v))
                (out (make-vector m #f)))
           (default-ws-pool-for-each-range! 4 m
             (lambda (_wid _scratch lo hi)
               (do ((idx lo (fx+ idx 1))) ((fx>= idx hi))
                 (vector-set! out idx (fn (vector-ref v idx))))))
           (vector->list out)))))

;; Rebind a `dag-access` list through `(old-id . new-id)` swap pairs (`stage-slot = 0 -> 1`),
;; preserving exact Coffman-Bernstein regions and hard-fence metadata with O(1) allocation.
(def (%rebind-dag-access-list accs (swap-pairs : :list))
  (let lp ((xs accs) (out '()))
    (if (null? xs)
      (reverse out)
      (let* ((a  (car xs))
             (h  (dag-access-buf-id a))
             (pr (assv h swap-pairs)))
        (lp (cdr xs)
            (cons (if pr (make-dag-access (cdr pr) (dag-access-region a)) a) out))))))

(def (%clone-rebind-dag-nodes (nodes : :vector) (swap-pairs : :list)) => :vector
  (let* ((n   (vector-length nodes))
         (out (make-vector n #f)))
    (do ((i 0 (fx+ i 1))) ((fx>= i n) out)
      (let ((dn (vector-ref nodes i)))
        (vector-set! out i
          (if (and (dag-node? dn) (not (dag-node-hard-fence? dn)))
            (make-dag-node (%rebind-dag-access-list (dag-node-reads dn) swap-pairs)
                           (%rebind-dag-access-list (dag-node-writes dn) swap-pairs)
                           #f)
            dn))))))

;; O(1)-per-dispatch template handle-rebind clone with full DAG & Concurrent-DAG
;; cache propagation (`stage-slot = 0 -> 1`): prevents double-buffered streaming
;; prefill from silently falling back to serial dispatch on `stage-slot = 1`.
(def (graph-tape-clone-template-with-dag!
       (tpl : compiled-tape-template) (swap-pairs : :list)) => compiled-tape-template
  (let* ((src-u8 (compiled-tape-template-tape-u8 tpl))
         (cloned (clone-compiled-tape-template-rebind-handles tpl swap-pairs))
         (dst-u8 (compiled-tape-template-tape-u8 cloned))
         (nodes  (graph-tape-dag-lookup src-u8))
         (chit   (graph-tape-conc-tpl-lookup src-u8)))
    (when (vector? nodes)
      (graph-tape-dag-put-meta! dst-u8 (%clone-rebind-dag-nodes nodes swap-pairs)))
    (cond
      ((eq? chit 'serial)
       (graph-tape-conc-tpl-put! dst-u8 'serial))
      ((compiled-tape-template? chit)
       (graph-tape-conc-tpl-put! dst-u8
         (clone-compiled-tape-template-rebind-handles (:- chit compiled-tape-template) swap-pairs))))
    cloned))

;; Reusable profitability-gated Concurrent-DAG compiler for dynamic stitched
;; single-CB tapes (OOPP pyramidal prefill + `expert-slab-prefill-amx-ind`).
;; Uses `ws-steal-pool` parallel block compilation for multi-layer tapes (`nd >= 48`)
;; and updates `graph-tape-dag-stats` identically to cached template compilation.
;; Returns `(values submit-tape submit-nd conc?)`.
(def (graph-tape-compile-stitched-concurrent-tape!
       (enc : graph-tape-encoder) (raw-tape : :u8vector)
       (nodes : :vector) (raw-nd : :fixnum))
  (if (or (not (*graph-tape-enable-concurrent-dag*))
          (fx<= raw-nd 3)
          (not (fx= (vector-length nodes) raw-nd)))
    (values raw-tape raw-nd #f)
    (let* ((par (%dag-ws-par-mapper raw-nd))
           (st  (%dag-stats-for enc)))
      (let-values (((cu8 cnd _cp0 _cp1 _cbt nbars nsav conc?)
                    (dag-compile-segmented-concurrent-template!
                      raw-tape nodes +oopp-dag-empty-u32+ +oopp-dag-empty-u32+ +oopp-dag-empty-u32+
                      10 par)))
        (using (s st :- dag-conc-stats)
          (set! s.conc-compiles (fx+ s.conc-compiles 1))
          (if conc?
            (begin
              (set! s.conc-adopted (fx+ s.conc-adopted 1))
              (set! s.barriers-emitted (fx+ s.barriers-emitted nbars))
              (set! s.barriers-saved (fx+ s.barriers-saved nsav)))
            (set! s.serial-fallbacks (fx+ s.serial-fallbacks 1))))
        (if conc? (values cu8 cnd #t) (values raw-tape raw-nd #f))))))

;; Profitability-gated Concurrent-DAG compiler for dynamic single-CB OOPP prefill waves.
(def (graph-tape-compile-oopp-concurrent-tape! (enc : graph-tape-encoder))
  (def raw-tape (graph-tape-encoder-tape-u8 enc))
  (def raw-nd   (graph-tape-encoder-tape-len enc))
  (if (or (not (*graph-tape-enable-concurrent-dag*)) (fx<= raw-nd 3))
    (values raw-tape raw-nd)
    (let ((nodes (graph-tape-dag-freeze! enc raw-tape raw-nd dag-extract-conservative-node)))
      (let-values (((sub-tape sub-nd _conc?)
                    (graph-tape-compile-stitched-concurrent-tape! enc raw-tape nodes raw-nd)))
        (values sub-tape sub-nd)))))

;; Resolve profitability-gated Concurrent-DAG tape for direct `graph-tape-submit-range-raw!`.
;; Cached 1:1 against the raw `compiled-tape-template`'s immutable `tape-u8` key, so
;; hot decode/verify/prefill steps run in O(#patches) with zero DAG recomputation.
;; Returns `(values submit-tape submit-nd)`.
(def (graph-tape-resolve-concurrent-tape!
       (enc : graph-tape-encoder) (raw-tape : :u8vector) (raw-nd : :fixnum)
       (tpl : :t) (pos0 : :fixnum) (B : :fixnum))
  (cond
    ((or (not (*graph-tape-enable-concurrent-dag*))
         (not (compiled-tape-template? tpl))
         (fx<= raw-nd 1))
     (values raw-tape raw-nd))
    (else
     (let* ((st    (%dag-stats-for enc))
            (comp? (%enc-oopp-compacted? enc))
            (hit   (graph-tape-conc-tpl-lookup raw-tape)))
       (cond
         ((eq? hit 'serial)
          (using (s st :- dag-conc-stats)
            (set! s.conc-hits (fx+ s.conc-hits 1)))
          (values raw-tape raw-nd))
         ((compiled-tape-template? hit)
          (let ((ctpl (:- hit compiled-tape-template)))
            (using (s st :- dag-conc-stats)
              (set! s.conc-hits (fx+ s.conc-hits 1)))
            (apply-tape-template-patches! ctpl pos0 B)
            (when comp?
              (%enc-patch-oopp-kv-pos! enc
                (compiled-tape-template-tape-u8 ctpl)
                (compiled-tape-template-pos0-offs ctpl)
                (compiled-tape-template-pos0p1-offs ctpl)))
            (values (compiled-tape-template-tape-u8 ctpl)
                    (compiled-tape-template-n-dispatches ctpl))))
         (else
          (let ((nodes (graph-tape-dag-lookup raw-tape)))
            (if (not (and (vector? nodes) (fx= (vector-length nodes) raw-nd)))
              (values raw-tape raw-nd)
              (let ((rtpl (:- tpl compiled-tape-template)))
                (let-values (((cu8 cnd cp0 cp1 cbt nbars nsav conc?)
                              (dag-compile-segmented-concurrent-template!
                                raw-tape nodes
                                (compiled-tape-template-pos0-offs rtpl)
                                (compiled-tape-template-pos0p1-offs rtpl)
                                (compiled-tape-template-batch-quads rtpl)
                                10 (%dag-ws-par-mapper raw-nd))))
                  (using (s st :- dag-conc-stats)
                    (set! s.conc-compiles (fx+ s.conc-compiles 1))
                    (if conc?
                      (begin
                        (set! s.conc-adopted (fx+ s.conc-adopted 1))
                        (set! s.barriers-emitted (fx+ s.barriers-emitted nbars))
                        (set! s.barriers-saved (fx+ s.barriers-saved nsav)))
                      (set! s.serial-fallbacks (fx+ s.serial-fallbacks 1))))
                  (if conc?
                    (let ((ctpl (make-compiled-tape-template
                                  cu8 cnd cp0 cp1 cbt
                                  (compiled-tape-template-last-batch rtpl)
                                  (compiled-tape-template-end-E rtpl)
                                  (compiled-tape-template-end-k rtpl)
                                  (compiled-tape-template-end-tw-buf rtpl)
                                  (compiled-tape-template-end-gdn rtpl)
                                  (compiled-tape-template-end-lm-nb rtpl))))
                      (graph-tape-conc-tpl-put! raw-tape ctpl)
                      (apply-tape-template-patches! ctpl pos0 B)
                      (when comp?
                        (%enc-patch-oopp-kv-pos! enc cu8 cp0 cp1))
                      (values cu8 cnd))
                    (begin
                      (graph-tape-conc-tpl-put! raw-tape 'serial)
                      (values raw-tape raw-nd)))))))))))))
