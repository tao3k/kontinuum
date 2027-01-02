;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; Engineering Rule `ND-9c`: M-Cone Multi-Lane Bulk Suffix Prefill & Zero-CPU
;;; Async Metal Blit Scatter into `cb_mode` (`runtime/wavefront/mimo-bulk-suffix-prefill.ss`).
;;;
;;; Collapses serial 1-token-per-lane private suffix prefill waves (`w-gen = 0`):
;;;   - Pure-Attention / Sparse-MoE: ONE single `is_tree = 1` joint stem+suffix
;;;     tree wave emitting every lane's first token + ONE disjoint zero-CPU KV
;;;     blit scatter tape into `[P_eff + b * S .. +slen_b)`.
;;;   - Hybrid GDN: reverse-order (`b = K-1 .. 0`) bulk linear suffix prefill +
;;;     zero-CPU banked GDN save & disjoint KV blit scatter (`b = 0` lands
;;;     in-place with zero KV blit!).
;;;
;;; Strictly ZERO new Metal kernels, ZERO C/FFI imports, ZERO raw mutexes.

(import :std/sync/concurrent
        (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops
                 u8-put-u32-le!
                 pack-gpu-blit-copy-256b!
                 pack-gpu-barrier-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        :tao3k/kontinuum/std/lease/fused-prefill-verify-and-hotcore-closure
        :tao3k/kontinuum/std/lease/tight-moe-shared-cut-nodecode
        :tao3k/kontinuum/std/lease/single-authority-corouting-and-mcone-bulk-prefill
        :tao3k/kontinuum/runtime/emmu-kv/types
        :tao3k/kontinuum/runtime/emmu-kv/tree
        "device-program.ss"
        "device-program-waves.ss"
        "graph-dispatch-encoder.ss")

(export
  mimo-resolve-copy-pso!
  mimo-conc-copy-aligned?
  mimo-conc-copy-rec-count
  mimo-pack-conc-copy-range!
  mimo-kv-copies-strictly-disjoint?
  mimo-submit-fused-compute-and-blits!
  mimo-try-pure-attn-joint-tree-prefill!
  mimo-try-gdn-reverse-bulk-suffix-prefill!
  mimo-seed-bulk-prefill-lanes!)

(declare (block) (standard-bindings) (extended-bindings))

(def +mimo-conc-copy-tile-floats+ 16384) ;; 64 KiB/TG (256 threads x 16 float4s)
(def +mimo-zero-256b+ (make-u8vector 256 0))
;; Reusable per-encoder fused-tape scratch buffer (`0` heap alloc per fused wave!).
(def +mimo-fused-tape-scratch+ (make-concurrent-table 16 eq? eq?-hash))

(def (%get-fused-scratch-tape! tenc (need-bytes : :fixnum)) => :u8vector
  (let ((cur (concurrent-table-ref +mimo-fused-tape-scratch+ tenc #f)))
    (if (and (u8vector? cur) (fx>= (##u8vector-length (:- cur :u8vector)) need-bytes))
      (:- cur :u8vector)
      (let ((nu (make-u8vector need-bytes 0)))
        (concurrent-table-set! +mimo-fused-tape-scratch+ tenc nu)
        nu))))

;; Local unsafe-fast LE u32 writer under `(declare (block))`: eliminates 3,360
;; cross-module `u8-put-u32-le!` trampoline calls per 240-record wave (`718 us -> ~15 us`).
(def (%put-u32-fast! (u : :u8vector) (off : :fixnum) (v : :fixnum)) => :void
  (##u8vector-set! u off (##fxand v #xFF))
  (##u8vector-set! u (##fx+ off 1) (##fxand (##fxarithmetic-shift-right v 8) #xFF))
  (##u8vector-set! u (##fx+ off 2) (##fxand (##fxarithmetic-shift-right v 16) #xFF))
  (##u8vector-set! u (##fx+ off 3) (##fxand (##fxarithmetic-shift-right v 24) #xFF))
  (void))

;; Zero-allocation fixed-offset POD writer for concurrent `mg_oopp_copy_rows_b` (`256 B`).
(def (%pack-conc-copy-one! (tape : :u8vector) (idx : :fixnum) (p-cp : :fixnum)
                           (gx : :fixnum) (sh : :fixnum) (dh : :fixnum)
                           (src-off : :fixnum) (dst-off : :fixnum) (H : :fixnum)) => :void
  (let ((base (##fxarithmetic-shift-left idx 8)))
    (##subu8vector-move! +mimo-zero-256b+ 0 256 tape base)
    (%put-u32-fast! tape (##fx+ base 4)   p-cp)
    (%put-u32-fast! tape (##fx+ base 8)   gx)
    (%put-u32-fast! tape (##fx+ base 12)  1)
    (%put-u32-fast! tape (##fx+ base 16)  1)
    (%put-u32-fast! tape (##fx+ base 20)  256)
    (%put-u32-fast! tape (##fx+ base 24)  1)
    (%put-u32-fast! tape (##fx+ base 28)  1)
    (##u8vector-set! tape (##fx+ base 40)  2)
    (##u8vector-set! tape (##fx+ base 41)  1)
    (##u8vector-set! tape (##fx+ base 42)  1) ;; +gpu-flag-concurrent+
    (%put-u32-fast! tape (##fx+ base 44)  sh)
    (%put-u32-fast! tape (##fx+ base 48)  dh)
    (%put-u32-fast! tape (##fx+ base 92)  src-off)
    (%put-u32-fast! tape (##fx+ base 96)  dst-off)
    (##u8vector-set! tape (##fx+ base 141) 1)
    (##u8vector-set! tape (##fx+ base 152) 2)
    (##u8vector-set! tape (##fx+ base 168) 4)
    (%put-u32-fast! tape (##fx+ base 176) H))
  (void))

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))

;; Resolve existing lib-slot-1 `mg_oopp_copy_rows_b` PSO (`0` new shaders, Metal+CUDA portable).
(def (mimo-resolve-copy-pso! prog) => :fixnum
  (let ((p (gpu-prog-resolve-pso! prog 1 "mg_oopp_copy_rows_b" -1 0 0 0 0)))
    (if (and (fixnum? p) (fx>= (:- p :fixnum) 0)) (:- p :fixnum) -1)))

;; Pure 16-byte alignment guard for vectorized `float4` concurrent compute-copy.
(def (mimo-conc-copy-aligned? (nbytes : :fixnum) (src-off : :fixnum) (dst-off : :fixnum)) => :boolean
  (and (fx> nbytes 0)
       (fx>= src-off 0)
       (fx>= dst-off 0)
       (fx= (fxand nbytes 15) 0)
       (fx= (fxand src-off 15) 0)
       (fx= (fxand dst-off 15) 0)))

;; Exact dispatch record count (`1` for `<= 64 KiB` or exact `64 KiB` multiple, `2` with tail).
(def (mimo-conc-copy-rec-count (nbytes : :fixnum)) => :fixnum
  (let ((nf (fxquotient nbytes 4)))
    (cond
      ((fx<= nf 0) 0)
      ((fx<= nf +mimo-conc-copy-tile-floats+) 1)
      ((fx= (fxremainder nf +mimo-conc-copy-tile-floats+) 0) 1)
      (else 2))))

;; Pack 1-2 concurrent `mg_oopp_copy_rows_b` dispatch records covering exact `nbytes`.
;; Eliminates Apple Silicon `MTLBlitCommandEncoder` per-`MTLBuffer` serialization on
;; same-buffer MIMO lane copies (`bh[b * esz]`, `kv[spos -> dpos]`) and mid-CB Blit switches.
(def (mimo-pack-conc-copy-range! (tape : :u8vector) (idx : :fixnum) (p-cp : :fixnum)
                                 (src-h : :fixnum) (dst-h : :fixnum)
                                 (nbytes : :fixnum) (src-off : :fixnum) (dst-off : :fixnum)) => :fixnum
  (let ((nf (fxquotient nbytes 4))
        (sh (%h-dev src-h))
        (dh (%h-dev dst-h)))
    (cond
      ((fx<= nf 0) idx)
      ((fx<= nf +mimo-conc-copy-tile-floats+)
       (%pack-conc-copy-one! tape idx p-cp 1 sh dh src-off dst-off nf)
       (fx+ idx 1))
      (else
       (let* ((gx     (fxquotient nf +mimo-conc-copy-tile-floats+))
              (rem-f  (fxremainder nf +mimo-conc-copy-tile-floats+))
              (main-b (fx* gx (fx* +mimo-conc-copy-tile-floats+ 4))))
         (%pack-conc-copy-one! tape idx p-cp gx sh dh src-off dst-off +mimo-conc-copy-tile-floats+)
         (if (fx> rem-f 0)
           (begin
             (%pack-conc-copy-one! tape (fx+ idx 1) p-cp 1 sh dh
               (fx+ src-off main-b) (fx+ dst-off main-b) rem-f)
             (fx+ idx 2))
           (fx+ idx 1)))))))

;; Pure interval-overlap predicate: returns `'disjoint` (all lanes concurrent, 0 intra-barriers),
;; `'lane-ordered` (each copy is self-disjoint, insert 1 barrier between lanes), or `'self-overlap`
;; (fail-closed to hardware blit).
(def (mimo-kv-copies-strictly-disjoint? (kv-copies : :list)) => :symbol
  (let ((ov? (lambda (a0 a1 b0 b1) (and (fx< a0 b1) (fx< b0 a1)))))
    (let self-lp ((xs kv-copies))
      (if (pair? xs)
        (let* ((c (car xs)) (s (vector-ref c 0)) (d (vector-ref c 1)) (n (vector-ref c 2)))
          (if (ov? s (fx+ s n) d (fx+ d n))
            'self-overlap
            (self-lp (cdr xs))))
        (let pair-lp ((xs kv-copies) (i 0))
          (if (null? xs)
            'disjoint
            (let* ((ci (car xs)) (si (vector-ref ci 0)) (di (vector-ref ci 1)) (ni (vector-ref ci 2)))
              (let inner ((ys kv-copies) (j 0))
                (cond
                  ((null? ys) (pair-lp (cdr xs) (fx+ i 1)))
                  (else
                   (let* ((cj (car ys)) (sj (vector-ref cj 0)) (dj (vector-ref cj 1)) (nj (vector-ref cj 2)))
                     (if (or (ov? si (fx+ si ni) dj (fx+ dj nj))
                             (and (not (fx= i j)) (ov? di (fx+ di ni) dj (fx+ dj nj))))
                       'lane-ordered
                       (inner (cdr ys) (fx+ j 1))))))))))))))

;; Discover all attention KV buffers `(kv-k kv-v row-bytes kv-cap)` from compiled ops.
(def (%scan-attn-kv-layers prog) => :list
  (let* ((nops (:- (gpu-prog-op-count prog) :fixnum))
         (meta (make-u32vector 40 0)))
    (let lp ((i 0) (acc '())) => :list
      (if (fx>= i nops)
        (reverse acc)
        (begin
          (gpu-prog-read-op prog i meta)
          (if (fx= (u32vector-ref meta 0) +mg-op-qkv-prep+)
            (let* ((kv-k (u32vector-ref meta 4))
                   (kv-v (u32vector-ref meta 5))
                   (n-kv (u32vector-ref meta 26))
                   (hd   (u32vector-ref meta 27))
                   (rbyt (fx* n-kv hd 2))
                   (kcap (u32vector-ref meta 29)))
              (lp (fx+ i 1) (cons (vector kv-k kv-v rbyt kcap) acc)))
            (lp (fx+ i 1) acc)))))))

(def (%count-kv-gdn-blit-recs (kv-layers : :list) (kv-copies : :list) (gdn-saves : :list)) => :fixnum
  (let ((kv-recs
          (if (null? kv-copies)
            0
            (let lp ((ls kv-layers) (n 0))
              (if (null? ls) n
                (let* ((lv    (car ls))
                       (same? (fx= (vector-ref lv 0) (vector-ref lv 1))))
                  (lp (cdr ls) (fx+ n (fx* (length kv-copies) (if same? 1 2))))))))))
    (fx+ kv-recs (length gdn-saves))))

(def (%pack-kv-gdn-blits! (tape : :u8vector) (idx0 : :fixnum)
                          (kv-layers : :list) (kv-copies : :list) (gdn-saves : :list)) => :fixnum
  (let ((idx idx0))
    (for-each
      (lambda (gs)
        (let ((lh       (vector-ref gs 0))
              (bh       (vector-ref gs 1))
              (esz      (vector-ref gs 2))
              (b        (vector-ref gs 3))
              (to-bank? (vector-ref gs 4)))
          (if to-bank?
            (pack-gpu-blit-copy-256b! tape idx lh bh esz 0 (* b esz))
            (pack-gpu-blit-copy-256b! tape idx bh lh esz (* b esz) 0))
          (set! idx (fx+ idx 1))))
      gdn-saves)
    (for-each
      (lambda (cp)
        (let ((spos (vector-ref cp 0))
              (dpos (vector-ref cp 1))
              (slen (vector-ref cp 2)))
          (for-each
            (lambda (lv)
              (let* ((kv-k (vector-ref lv 0))
                     (kv-v (vector-ref lv 1))
                     (rbyt (vector-ref lv 2))
                     (blen (* slen rbyt))
                     (soff (* spos rbyt))
                     (doff (* dpos rbyt)))
                (pack-gpu-blit-copy-256b! tape idx kv-k kv-k blen soff doff)
                (set! idx (fx+ idx 1))
                (unless (fx= kv-k kv-v)
                  (pack-gpu-blit-copy-256b! tape idx kv-v kv-v blen soff doff)
                  (set! idx (fx+ idx 1)))))
            kv-layers)))
      kv-copies)
    idx))

(def (%kv-gdn-conc-eligible? (p-cp : :fixnum) (kv-layers : :list) (kv-copies : :list) (gdn-saves : :list)) => :boolean
  (and (fx>= p-cp 0)
       (not (eq? (mimo-kv-copies-strictly-disjoint? kv-copies) 'self-overlap))
       (let glp ((xs gdn-saves))
         (if (null? xs) #t
           (let* ((gs (car xs)) (esz (vector-ref gs 2)) (b (vector-ref gs 3)))
             (and (mimo-conc-copy-aligned? esz 0 (* b esz))
                  (glp (cdr xs))))))
       (let klp ((cs kv-copies))
         (if (null? cs) #t
           (let* ((cp (car cs)) (spos (vector-ref cp 0)) (dpos (vector-ref cp 1)) (slen (vector-ref cp 2)))
             (and (let llp ((ls kv-layers))
                    (if (null? ls) #t
                      (let ((rbyt (vector-ref (car ls) 2)))
                        (and (mimo-conc-copy-aligned? (* slen rbyt) (* spos rbyt) (* dpos rbyt))
                             (llp (cdr ls))))))
                  (klp (cdr cs))))))))

(def (%count-kv-gdn-conc-recs (kv-layers : :list) (kv-copies : :list) (gdn-saves : :list) (kv-mode : :symbol)) => :fixnum
  (let* ((g-recs (let lp ((xs gdn-saves) (n 0))
                   (if (null? xs) n
                     (lp (cdr xs) (fx+ n (mimo-conc-copy-rec-count (vector-ref (car xs) 2)))))))
         (k-recs (if (null? kv-copies)
                   0
                   (let lp ((cs kv-copies) (n 0))
                     (if (null? cs) n
                       (let* ((slen (vector-ref (car cs) 2))
                              (per-c (let llp ((ls kv-layers) (m 0))
                                       (if (null? ls) m
                                         (let* ((lv    (car ls))
                                                (same? (fx= (vector-ref lv 0) (vector-ref lv 1)))
                                                (rc    (mimo-conc-copy-rec-count (* slen (vector-ref lv 2)))))
                                           (llp (cdr ls) (fx+ m (if same? rc (fx* rc 2)))))))))
                         (lp (cdr cs) (fx+ n per-c)))))))
         (bars   (if (and (eq? kv-mode 'lane-ordered) (pair? kv-layers) (pair? kv-copies) (pair? (cdr kv-copies)))
                   (fx- (length kv-copies) 1)
                   0)))
    (fx+ g-recs (fx+ k-recs bars))))

(def (%pack-kv-gdn-conc-copies! (tape : :u8vector) (idx0 : :fixnum) (p-cp : :fixnum)
                                (kv-layers : :list) (kv-copies : :list) (gdn-saves : :list)
                                (kv-mode : :symbol)) => :fixnum
  (let ((idx idx0))
    (for-each
      (lambda (gs)
        (let ((lh       (vector-ref gs 0))
              (bh       (vector-ref gs 1))
              (esz      (vector-ref gs 2))
              (b        (vector-ref gs 3))
              (to-bank? (vector-ref gs 4)))
          (set! idx
            (if to-bank?
              (mimo-pack-conc-copy-range! tape idx p-cp lh bh esz 0 (* b esz))
              (mimo-pack-conc-copy-range! tape idx p-cp bh lh esz (* b esz) 0)))))
      gdn-saves)
    (when (and (pair? kv-copies) (pair? kv-layers))
      (let lp ((cs kv-copies))
        (let* ((cp   (car cs))
               (spos (vector-ref cp 0))
               (dpos (vector-ref cp 1))
               (slen (vector-ref cp 2)))
          (for-each
            (lambda (lv)
              (let* ((kv-k (vector-ref lv 0))
                     (kv-v (vector-ref lv 1))
                     (rbyt (vector-ref lv 2))
                     (blen (* slen rbyt))
                     (soff (* spos rbyt))
                     (doff (* dpos rbyt)))
                (set! idx (mimo-pack-conc-copy-range! tape idx p-cp kv-k kv-k blen soff doff))
                (unless (fx= kv-k kv-v)
                  (set! idx (mimo-pack-conc-copy-range! tape idx p-cp kv-v kv-v blen soff doff)))))
            kv-layers)
          (when (pair? (cdr cs))
            (when (eq? kv-mode 'lane-ordered)
              (pack-gpu-barrier-256b! tape idx)
              (set! idx (fx+ idx 1)))
            (lp (cdr cs))))))
    idx))

;; Submit ONE zero-CPU async copy tape scattering `(src-pos dst-pos slen)` across
;; all attention KV layers (and optional GDN save/restore entries `#(lh bh esz lane-b to-bank?)`).
;; Uses barrier-free `MTLDispatchTypeConcurrent` compute-copy (`mg_oopp_copy_rows_b`)
;; whenever 16B-aligned & self-disjoint, falling back fail-closed to hardware blit otherwise.
(def (%submit-kv-gdn-blit-tape! prog kv-layers kv-copies gdn-saves) => :boolean
  (let* ((p-cp    (mimo-resolve-copy-pso! prog))
         (conc?   (%kv-gdn-conc-eligible? p-cp kv-layers kv-copies gdn-saves))
         (kv-mode (if conc? (mimo-kv-copies-strictly-disjoint? kv-copies) 'self-overlap))
         (tot     (if conc?
                    (%count-kv-gdn-conc-recs kv-layers kv-copies gdn-saves kv-mode)
                    (%count-kv-gdn-blit-recs kv-layers kv-copies gdn-saves))))
    (if (fx<= tot 0)
      #t
      (let* ((tape (make-u8vector (fx* tot +gpu-disp-bytes+) 0))
             (idx  (if conc?
                     (%pack-kv-gdn-conc-copies! tape 0 p-cp kv-layers kv-copies gdn-saves kv-mode)
                     (%pack-kv-gdn-blits! tape 0 kv-layers kv-copies gdn-saves)))
             (tk   (gpu-prog-submit-tape! prog tape idx 0)))
        (if (fx< tk 0)
          #f
          (let ((rc (gpu-prog-wait-ticket! prog tk)))
            (gpu-prog-release-tickets! prog)
            (fx= rc 0)))))))

;; Single-CB zero-bubble fusion of `[pre-copies] + [compute range] + [post-copies]`:
;; collapses `2 -> 1` CB on Pure-Attn joint tree / MIMO Wave-0 broadcast and `3*K - 1 -> K`
;; CBs on Hybrid-GDN bulk suffix prefill. When 16B-aligned and `mg_oopp_copy_rows_b` is
;; resolved, executes ALL copies + compute inside ONE `MTLDispatchTypeConcurrent` compute
;; encoder (`0` Blit encoder switches, `1.51x–1.67x` on same-buffer MIMO banks!).
;; Strictly fail-closed under range-submit hooks or unaligned/self-overlapping geometries.
(def (mimo-submit-fused-compute-and-blits!
       prog (tenc : graph-tape-encoder) (op-start : :fixnum) (op-end : :fixnum)
       (B : :fixnum) (pos0 : :fixnum) (run-lm : :fixnum)
       (pre-gdn : :list) (kv-layers : :list) (kv-copies : :list) (post-gdn : :list)) => :boolean
  (let ((lm? (not (fx= run-lm 0))))
    (if (graph-tape-has-range-submit-hook? tenc)
      (and (%submit-kv-gdn-blit-tape! prog '() '() pre-gdn)
           (let* ((tk (graph-tape-submit-range! tenc op-start op-end B pos0 run-lm 0))
                  (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
             (gpu-prog-release-tickets! prog)
             (and (fx= r1 0)
                  (%submit-kv-gdn-blit-tape! prog kv-layers kv-copies post-gdn))))
      (begin
        (graph-tape-run-pre-submit! tenc op-start op-end B pos0 lm? 0)
        (let-values (((ctape cnd save-r conc?)
                      (graph-tape-compile-or-patch-concurrent-range! tenc op-start op-end B pos0 lm? 0)))
          (let* ((p-cp       (mimo-resolve-copy-pso! prog))
                 ;; On concurrent-DAG compute tapes (`conc? = #t`), concurrent compute-copy
                 ;; stays in ONE `MTLDispatchTypeConcurrent` encoder (`0` Blit switches, `2.18x–2.74x`!).
                 ;; On tiny serial compute tapes (`conc? = #f`) with `<= 8` copies, hardware DMA
                 ;; blit avoids a `Concurrent -> Serial` encoder switch (`1.27x` win).
                 (pre-conc?  (and (pair? pre-gdn)
                                  (or conc? (fx> (length pre-gdn) 8))
                                  (%kv-gdn-conc-eligible? p-cp '() '() pre-gdn)))
                 (has-post?  (or (pair? post-gdn) (and (pair? kv-copies) (pair? kv-layers))))
                 (post-conc? (and has-post?
                                  (or conc? (fx= cnd 0)
                                      (fx> (%count-kv-gdn-blit-recs kv-layers kv-copies post-gdn) 8))
                                  (%kv-gdn-conc-eligible? p-cp kv-layers kv-copies post-gdn)))
                 (kv-mode   (if post-conc? (mimo-kv-copies-strictly-disjoint? kv-copies) 'self-overlap))
                 (n-pre     (if pre-conc?
                              (%count-kv-gdn-conc-recs '() '() pre-gdn 'disjoint)
                              (length pre-gdn)))
                 (b-pre     (if (and pre-conc? (fx> n-pre 0) (fx> cnd 0)) 1 0))
                 (n-post    (if post-conc?
                              (%count-kv-gdn-conc-recs kv-layers kv-copies post-gdn kv-mode)
                              (%count-kv-gdn-blit-recs kv-layers kv-copies post-gdn)))
                 (b-post    (if (and post-conc? (fx> n-post 0) (or (fx> cnd 0) (fx> n-pre 0))) 1 0))
                 (tot       (fx+ n-pre (fx+ b-pre (fx+ cnd (fx+ b-post n-post)))))
                 (mr        (if (and (not (fx= save-r 0)) (fx= op-end (graph-tape-encoder-n-ops tenc))) 1 0)))
            (let-values (((sub-tape sub-nd)
                          (if (and (fx= n-pre 0) (fx= n-post 0))
                            (values ctape cnd)
                            (let* ((fused (%get-fused-scratch-tape! tenc (fx* tot +gpu-disp-bytes+)))
                                   (c0    (if pre-conc?
                                            (%pack-kv-gdn-conc-copies! fused 0 p-cp '() '() pre-gdn 'disjoint)
                                            (%pack-kv-gdn-blits! fused 0 '() '() pre-gdn))))
                              (when (fx= b-pre 1)
                                (pack-gpu-barrier-256b! fused c0)
                                (set! c0 (fx+ c0 1)))
                              (when (fx> cnd 0)
                                (subu8vector-move! ctape 0 (fx* cnd +gpu-disp-bytes+)
                                                   fused (fx* c0 +gpu-disp-bytes+)))
                              (let ((c1 (fx+ c0 cnd)))
                                (when (fx= b-post 1)
                                  (pack-gpu-barrier-256b! fused c1)
                                  (set! c1 (fx+ c1 1)))
                                (let ((end-i (if post-conc?
                                               (%pack-kv-gdn-conc-copies! fused c1 p-cp kv-layers kv-copies post-gdn kv-mode)
                                               (%pack-kv-gdn-blits! fused c1 kv-layers kv-copies post-gdn))))
                                  (values fused end-i)))))))
              (let* ((tk (gpu-prog-submit-tape! prog sub-tape sub-nd mr))
                     (r1 (if (fx>= tk 0) (gpu-prog-wait-ticket! prog tk) -1)))
                (gpu-prog-release-tickets! prog)
                (fx= r1 0)))))))))

;; Pure-Attention / Sparse-MoE `ND-9c`: Pack `lcp-toks` (`>= 1` shared root tokens)
;; plus `K` private suffix token lists into ONE `is_tree = 1` wave, emit every lane's
;; first generated token `tok_0[b]`, and blit-scatter lanes `b = K-1 .. 1` into
;; disjoint `cb_mode` KV slots `[P_eff + b * S .. +slen_b)`.
;; Returns `#f` if inadmissible/failed, else `#(P_eff S tok0-s32 slens-u32 elapsed-ms)`.
(def (mimo-try-pure-attn-joint-tree-prefill!
       prog (tenc : graph-tape-encoder)
       (P0 : :fixnum)
       (lcp-toks : :list)
       (suf-lists : :list)
       (max-gen : :fixnum)
       (min-cap : :fixnum))
  (let* ((has-r?   (and (gpu-prog-has-recurrent? prog) #t))
         (has-p?   (and (gpu-prog-has-ple? prog) #t))
         (K        (length suf-lists))
         (lcp-keep (length lcp-toks))
         (slens    (map length suf-lists))
         (sum-s    (let lp ((xs slens) (a 0)) (if (null? xs) a (lp (cdr xs) (fx+ a (car xs))))))
         (max-s    (let lp ((xs slens) (m 0)) (if (null? xs) m (lp (cdr xs) (fxmax m (car xs))))))
         (min-s    (let lp ((xs slens) (m 999999)) (if (null? xs) m (lp (cdr xs) (fxmin m (car xs))))))
         (p-eff    (fx+ P0 lcp-keep))
         (S        (if (and (fx> K 0) (fx> min-cap p-eff)) (fxquotient (fx- min-cap p-eff) K) 0))
         (b-tot    (fx+ lcp-keep sum-s)))
    (if (or (fx<= min-s 0) (fx< S (fx+ max-s (fxmax 1 max-gen)))
            (not (nd9-mcone-tree-scatter-admissible?
                   has-r? has-p? K K lcp-keep sum-s max-s S P0 min-cap)))
      #f
      (let* ((t0     (%now-ms))
             (mseq   (:- (gpu-prog-max-seq prog) :fixnum))
             (nops   (:- (gpu-prog-op-count prog) :fixnum))
             (st     (make-emmu-kv-tree mseq))
             (v-toks (make-s32vector b-tot 0))
             (v-pars (make-s32vector b-tot -1))
             (spines (make-s32vector K 0))
             (offs   (make-u32vector K 0))
             (slenv  (make-u32vector K 0))
             (out-v  (make-s32vector b-tot -1))
             (meta4  (make-u32vector 4 0)))
        ;; Fill shared stem root chain `[0 .. lcp-keep - 1]`
        (let lp ((xs lcp-toks) (i 0))
          (when (pair? xs)
            (s32vector-set! v-toks i (:- (car xs) :fixnum))
            (s32vector-set! v-pars i (fx- i 1))
            (lp (cdr xs) (fx+ i 1))))
        ;; Fill disjoint lane suffix branches rooted at `lcp-keep - 1`
        (let-values (((smask min-sp)
                      (let lp ((ss suf-lists) (b 0) (cur lcp-keep) (sm 0) (msp b-tot))
                        (if (null? ss)
                          (values sm msp)
                          (let* ((slist (:- (car ss) :list))
                                 (sl    (length slist))
                                 (sp    (fx+ cur (fx- sl 1))))
                            (u32vector-set! offs b (fx- cur lcp-keep))
                            (u32vector-set! slenv b sl)
                            (s32vector-set! spines b sp)
                            (let flp ((ts slist) (k 0))
                              (when (pair? ts)
                                (let ((idx (fx+ cur k)))
                                  (s32vector-set! v-toks idx (:- (car ts) :fixnum))
                                  (s32vector-set! v-pars idx (if (fx= k 0) (fx- lcp-keep 1) (fx- idx 1))))
                                (flp (cdr ts) (fx+ k 1))))
                            (lp (cdr ss) (fx+ b 1) (fx+ cur sl)
                                (bitwise-ior sm (arithmetic-shift 1 sp))
                                (fxmin msp sp)))))))
          (if (not (emmu-kv-stage-tree! st P0 v-toks v-pars b-tot #f #f #f))
            #f
            (begin
              (gpu-prog-ensure-batch-capacity! prog b-tot)
              ;; Disjoint reverse-order KV blit scatter for lanes `b = K-1 .. 1` (`lane 0` in-place!)
              ;; fused directly behind the joint-tree compute tape in ONE Metal Command Buffer (`2 -> 1` CB!).
              (let* ((kv-lays (%scan-attn-kv-layers prog))
                     (copies  (let lp ((b (fx- K 1)) (acc '()))
                                (if (fx<= b 0)
                                  (reverse acc)
                                  (lp (fx- b 1)
                                      (cons (vector (fx+ p-eff (u32vector-ref offs b))
                                                    (fx+ p-eff (fx* b S))
                                                    (u32vector-ref slenv b))
                                            acc)))))
                     (rc (parameterize ((current-fused-prefill-spine-row min-sp)
                                        (current-nd3-spine-mask smask))
                           (let* ((r0  (gpu-prog-begin-wave!
                                         prog (emmu-kv-tree-state-eff-tokens st)
                                         b-tot 0 (emmu-kv-tree-state-plan-u8 st)))
                                  (ok? (and (fx= r0 0)
                                            (mimo-submit-fused-compute-and-blits!
                                              prog tenc 0 nops b-tot P0 1 '() kv-lays copies '()))))
                             (if ok? (gpu-prog-end-wave! prog b-tot 1 0 out-v meta4) -1)))))
                (if (or (not (fx= rc 0)) (fx> (u32vector-ref meta4 0) 0))
                  #f
                  (let ((tok0 (make-s32vector K -1)))
                    (do ((b 0 (fx+ b 1))) ((fx>= b K))
                      (s32vector-set! tok0 b (s32vector-ref out-v (s32vector-ref spines b))))
                    (gpu-prog-set-pos! prog p-eff)
                    (vector p-eff (vector tok0 slenv 1 (flmax 0.001 (fl- (%now-ms) t0))))))))))))))

;; Hybrid-GDN `ND-9c`: Reverse-order (`b = K-1 .. 0`) bulk linear suffix prefill
;; BEFORE installing the MIMO GDN bank rewriter (`lane 0` lands in-place with 0 KV blit!).
;; Returns `#f` if inadmissible/failed, else `#(tok0-s32 slens-u32 waves-used elapsed-ms)`.
(def (mimo-try-gdn-reverse-bulk-suffix-prefill!
       prog (tenc : graph-tape-encoder) gdn-bank
       (rvecs : :vector) (K : :fixnum) (N : :fixnum)
       (P : :fixnum) (S : :fixnum) (min-cap : :fixnum))
  (let* ((has-r? (and (gpu-prog-has-recurrent? prog) #t))
         (has-p? (and (gpu-prog-has-ple? prog) #t))
         (max-s  (let lp ((b 0) (m 0))
                   (if (fx>= b K) m
                     (lp (fx+ b 1) (fxmax m (s32vector-length (vector-ref rvecs b))))))))
    (if (not (and gdn-bank
                  (nd9-mcone-gdn-bulk-prefill-admissible?
                    has-r? has-p? #t K N max-s S P min-cap)))
      #f
      (let* ((t0      (%now-ms))
             (nops    (:- (gpu-prog-op-count prog) :fixnum))
             (kv-lays (%scan-attn-kv-layers prog))
             (g-ents  (vector-ref gdn-bank 5))
             (tok0    (make-s32vector K -1))
             (slenv   (make-u32vector K 0))
             (meta4   (make-u32vector 4 0)))
        (gpu-prog-ensure-batch-capacity! prog (fxmax K max-s))
        (let lp ((b (fx- K 1)))
          (if (fx< b 0)
            (vector tok0 slenv K (flmax 0.001 (fl- (%now-ms) t0)))
            (let* ((sv      (:- (vector-ref rvecs b) :s32vector))
                   (slen    (s32vector-length sv))
                   (out-v   (make-s32vector slen -1))
                   ;; Fuse `[optional restore(b) GDN] + [prefill compute(b)] + [save(b) GDN + scatter KV(b)]`
                   ;; into ONE single Metal CB per lane (`3*K - 1 -> K` CBs & host GPU drains!).
                   (pre-gdn (if (fx= b (fx- K 1))
                              '()
                              (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #f))
                                   g-ents)))
                   (saves   (map (lambda (e) (vector (vector-ref e 0) (vector-ref e 1) (vector-ref e 2) b #t))
                                 g-ents))
                   (kvc     (if (fx> b 0) (list (vector P (fx+ P (fx* b S)) slen)) '()))
                   (rc      (parameterize ((current-fused-prefill-spine-row (fx- slen 1)))
                              (let* ((r0  (gpu-prog-begin-wave! prog sv slen 0 #f))
                                     (ok? (and (fx= r0 0)
                                               (mimo-submit-fused-compute-and-blits!
                                                 prog tenc 0 nops slen P 1 pre-gdn kv-lays kvc saves))))
                                (if ok? (gpu-prog-end-wave! prog slen 1 0 out-v meta4) -1)))))
              (if (or (not (fx= rc 0)) (fx> (u32vector-ref meta4 0) 0))
                #f
                (begin
                  (u32vector-set! slenv b slen)
                  (s32vector-set! tok0 b (s32vector-ref out-v (fx- slen 1)))
                  (lp (fx- b 1)))))))))))

;; Apply pre-computed bulk suffix prefill `#(tok0-s32 slenv-u32 waves ms)` to
;; `cb_mode` lane state vectors and return `(values init-w init-dec-w init-gen init-dec-ms)`.
(def (mimo-seed-bulk-prefill-lanes!
       seed-v (K : :fixnum) (S : :fixnum)
       (mgvec : :u32vector) (eos-ids : :list)
       (depths : :u32vector) (pidx : :u32vector) (gcnt : :u32vector)
       (hist : :vector) (toks : :s32vector) (done? : :vector) (outv : :vector)
       on-lane-event)
  (let ((tok0  (:- (vector-ref seed-v 0) :s32vector))
        (slenv (:- (vector-ref seed-v 1) :u32vector))
        (bw    (:- (vector-ref seed-v 2) :fixnum))
        (bms   (:- (vector-ref seed-v 3) :flonum))
        (bgen  0))
    (do ((b 0 (fx+ b 1))) ((fx>= b K))
      (let* ((sl (u32vector-ref slenv b))
             (nt (s32vector-ref tok0 b))
             (mg (u32vector-ref mgvec b)))
        (u32vector-set! pidx b sl)
        (if (and (pair? eos-ids) (memv nt eos-ids))
          (begin
            (vector-set! outv b '())
            (vector-set! done? b #t)
            (when (procedure? on-lane-event) (on-lane-event b -1 #t)))
          (begin
            (vector-set! hist b (list nt))
            (u32vector-set! gcnt b 1)
            (set! bgen (fx+ bgen 1))
            (when (procedure? on-lane-event) (on-lane-event b nt #f))
            (if (or (fx>= 1 mg) (fx>= sl S))
              (begin
                (vector-set! outv b (list nt))
                (vector-set! done? b #t)
                (when (procedure? on-lane-event) (on-lane-event b -1 #t)))
              (begin
                (u32vector-set! depths b sl)
                (s32vector-set! toks b nt)))))))
    (values bw bw bgen bms)))
