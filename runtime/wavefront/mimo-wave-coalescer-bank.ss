;;; -*- Gerbil -*-
;;; SPDX-FileCopyrightText: 2026 tao3k team and Contributors
;;; SPDX-License-Identifier: Apache-2.0 AND LGPL-2.1-or-later
;;;
;;; MIMO Banked GDN/PLE Pool Lifecycle, Zero-CPU Blit Broadcast, Rewriter Stack,
;;; & Law-20 Compile-Only Antichain Pre-Warming
;;; (`runtime/wavefront/mimo-wave-coalescer-bank.ss`).
;;;
;;; Extracted from `mimo-wave-coalescer.ss` per Vyzo `26.02` modular style while
;;; preserving 100% export and binary ABI stability in the facade.

(declare (block) (standard-bindings) (extended-bindings))

(import (only-in :tao3k/kontinuum/std/ops/binary-cursor-ops pack-gpu-blit-copy-256b!)
        (only-in :tao3k/kontinuum/std/contracts/host-io-clock-port-capability host-clock-now-s)
        "device-program.ss"
        "graph-dispatch-spec.ss"
        "unified-wave-compiler.ss"
        "graph-dispatch-encoder.ss"
        "banked-gdn-pool.ss"
        "mimo-bulk-suffix-prefill.ss"
        :std/sync/concurrent
        :std/sync/atomic)

(export
  %mimo-discover-min-kv-cap-impl
  %mimo-gdn-bank-alloc
  %mimo-gdn-bank-free!
  %mimo-gdn-bank-make-reset-entries
  %mimo-gdn-bank-make-broadcast-entries
  %mimo-gdn-bank-w0-fuse-admissible?
  %mimo-gdn-bank-reset-lanes!
  %mimo-gdn-bank-broadcast-prefix!
  %mimo-gdn-bank-sig
  %mimo-gdn-bank-make-rw-tag
  %mimo-gdn-bank-install-rewriter!
  %mimo-gdn-bank-restore-rewriter!
  %mimo-coalescer-prewarm-tapes-impl!)

(def +mimo-bank-max-streams+   8)
(def +mimo-bank-max-ram-bytes+ 536870912)
;; Identity-keyed cache of pre-packed reset-lane tapes per `bank` (`(p-cp . lanes) -> (tape . nd)`):
;; eliminates per-call tape allocation & packing on repeated MIMO wave resets (`0` bank layout ABI change!).
(def +mimo-bank-reset-tape-cache+ (make-concurrent-table 16 eq? eq?-hash))

(def (%now-ms) => :flonum (fl* (host-clock-now-s) 1000.0))
(def (%h-dev (bid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-device+ bid))
(def (%h-w   (wid : :fixnum)) => :fixnum (bitwise-ior +dev-buf-weight+ wid))
(def (%cdiv (a : :fixnum) (b : :fixnum)) => :fixnum (fxquotient (fx+ a (fx- b 1)) b))

;; Model-blind scan of compiled `gpu-program` to find the tightest physical KV ring
;; capacity across ALL attention layers (prevents silent SWA wrap aliasing in `cb_mode`).
(def (%mimo-discover-min-kv-cap-impl prog) => :fixnum
  (let* ((mseq (:- (gpu-prog-max-seq prog) :fixnum))
         (nops (:- (gpu-prog-op-count prog) :fixnum))
         (meta (make-u32vector 40 0)))
    (let lp ((i 0 :- :fixnum) (best mseq :- :fixnum)) => :fixnum
      (if (fx>= i nops)
        best
        (begin
          (gpu-prog-read-op prog i meta)
          (if (fx= (u32vector-ref meta 0) +mg-op-qkv-prep+)
            (let ((kc (u32vector-ref meta 29))) ;; `u4 = kv_cap`
              (lp (fx+ i 1) (if (and (fx> kc 0) (fx< kc best)) kc best)))
            (lp (fx+ i 1) best)))))))

(def (%mimo-gdn-bank-alloc prog (K : :fixnum))
  (let* ((p-conv (gpu-prog-resolve-pso! prog 1 "mg_gdn_conv1d_silu_mimo_b" -1 0 0 0 0))
         (p-rec  (gpu-prog-resolve-pso! prog 1 "mg_gdn_recurrence_mimo_b" -1 0 0 0 0))
         (p-ple  (gpu-prog-resolve-pso! prog 1 "mg_ple_gate_and_conv_mimo_b" -1 0 0 0 0))
         (nops   (:- (gpu-prog-op-count prog) :fixnum))
         (meta   (make-u32vector 40 0)))
    (if (not (and (fixnum? p-conv) (fx>= p-conv 0) (fixnum? p-rec) (fx>= p-rec 0)))
      #f
      (let lp ((i 0) (specs '()) (tot-bytes 0))
        (cond
          ((fx>= i nops)
           (if (or (null? specs) (> tot-bytes +mimo-bank-max-ram-bytes+))
             #f
             (let ((cmap (make-hash-table)) (smap (make-hash-table)) (pmap (make-hash-table)))
               (let alloc-lp ((xs (reverse specs)) (alloc '()))
                 (if (null? xs)
                   (vector K p-conv p-rec cmap smap (reverse alloc) tot-bytes p-ple pmap)
                   (let* ((sp (car xs)) (op-i (vector-ref sp 0)) (kind (vector-ref sp 1))
                          (lh (vector-ref sp 2)) (esz (vector-ref sp 3))
                          (bh (gpu-prog-alloc-raw-buf! prog (* K esz) 1)))
                     (if (fx< bh 0)
                       (begin (for-each (lambda (e) (gpu-prog-free-buf! prog (vector-ref e 1))) alloc) #f)
                       (let ((ent (vector lh bh esz)))
                         (cond ((fx= kind +mg-op-gdn-conv-silu+) (hash-put! cmap op-i ent))
                               ((fx= kind +mg-op-ple-gate-conv+) (hash-put! pmap op-i ent))
                               (else (hash-put! smap op-i ent)))
                         (alloc-lp (cdr xs) (cons ent alloc))))))))))
          (else
           (gpu-prog-read-op prog i meta)
           (let ((k (u32vector-ref meta 0)))
             (cond
               ((fx= k +mg-op-ple-gate-conv+)
                (let* ((lh (u32vector-ref meta 4)) (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (or (not (and (fixnum? p-ple) (fx>= p-ple 0))) (fx<= esz 0)) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               ((fx= k +mg-op-gdn-conv-silu+)
                (let* ((lh (u32vector-ref meta 2)) (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (fx<= esz 0) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               ((fx= k +mg-op-gdn-recurrence+)
                (let* ((dk (u32vector-ref meta 27)) (lh (u32vector-ref meta 3)) (esz (gpu-prog-buf-byte-size prog lh)))
                  (if (or (not (fx= dk 128)) (fx<= esz 0)) #f
                    (lp (fx+ i 1) (cons (vector i k lh esz) specs) (+ tot-bytes (* K esz))))))
               (else (lp (fx+ i 1) specs tot-bytes))))))))))

(def (%mimo-gdn-bank-free! prog bank) => :void
  (when bank
    (concurrent-table-delete! +mimo-bank-reset-tape-cache+ bank)
    (for-each (lambda (e) (gpu-prog-free-buf! prog (vector-ref e 1)))
              (vector-ref bank 5)))
  (void))

;; Build pure `#(lh bh esz lane-b #t)` blit descriptors for fusing GDN lane resets
;; ahead of a MIMO compute wave inside ONE Metal Command Buffer (`2 -> 1` CB).
(def (%mimo-gdn-bank-make-reset-entries bank (lanes : :list)) => :list
  (if (or (not bank) (null? lanes))
    '()
    (let ((ents (vector-ref bank 5))
          (acc  '()))
      (for-each
        (lambda (e)
          (let ((lh  (vector-ref e 0))
                (bh  (vector-ref e 1))
                (esz (vector-ref e 2)))
            (for-each
              (lambda (b)
                (set! acc (cons (vector lh bh esz (:- b :fixnum) #t) acc)))
              lanes)))
        ents)
      (reverse acc))))

;; Build `#(lh bh esz lane-b #t)` blit descriptors for lanes `[0 .. count - 1]`
;; so Wave-0 MIMO prefix broadcast fuses directly into Wave-0 compute (`2 -> 1` CB).
(def (%mimo-gdn-bank-make-broadcast-entries bank (active-k : :fixnum := 0)) => :list
  (if (not bank)
    '()
    (let* ((cap-k (:- (vector-ref bank 0) :fixnum))
           (K     (if (and (fx> active-k 0) (fx< active-k cap-k)) active-k cap-k))
           (lanes (let lp ((b (fx- K 1)) (acc '()))
                    (if (fx< b 0) acc (lp (fx- b 1) (cons b acc))))))
      (%mimo-gdn-bank-make-reset-entries bank lanes))))

;; Silicon-calibrated profitability gate for fusing Wave-0 prefix broadcast
;; ahead of Wave-0 compute in 1 CB:
;;   - With zero-blit-switch concurrent compute-copy (`has-conc-copy? = #t` and
;;     16B-aligned bank slices), live Apple Silicon Metal 3 proves `1.51x–1.66x`
;;     wins across ALL `K = 1..8` and full 30L Hybrid-GDN banks (`16..240` copies).
;;   - Under the legacy serial blit fallback (`has-conc-copy? = #f`), stays capped
;;     strictly at `<= 8` blits (`1.17x–1.27x` win; avoids `>= 16` blit stalls).
(def (%mimo-gdn-bank-w0-fuse-admissible? bank (active-k : :fixnum := 0) (has-conc-copy? : :boolean := #f)) => :boolean
  (if (not bank)
    #f
    (let* ((cap-k (:- (vector-ref bank 0) :fixnum))
           (K     (if (and (fx> active-k 0) (fx< active-k cap-k)) active-k cap-k))
           (ents  (vector-ref bank 5))
           (n-bl  (fx* K (length ents))))
      (and (fx> n-bl 0)
           (if (and has-conc-copy?
                    (let lp ((xs ents))
                      (if (null? xs) #t
                        (and (mimo-conc-copy-aligned? (vector-ref (car xs) 2) 0 0)
                             (lp (cdr xs))))))
             #t
             (fx<= n-bl 8))))))

;; Broadcast frozen shared-prefix GPU GDN states (`conv_state` + `S_all`) into
;; selected physical lanes `lanes` (`0 <= b < K`) in ONE zero-CPU async GPU wave.
;; Uses barrier-free `MTLDispatchTypeConcurrent` `mg_oopp_copy_rows_b` (`1.62x–1.67x`
;; over serial `MTLBlitCommandEncoder` on same-buffer MIMO banks!), falling back
;; fail-closed to hardware blit when unaligned or PSO absent.
(def (%mimo-gdn-bank-reset-lanes! prog bank lanes) => :flonum
  (if (or (not bank) (null? lanes))
    0.0
    (let* ((t0    (%now-ms))
           (p-cp  (mimo-resolve-copy-pso! prog))
           (bht   (or (concurrent-table-ref +mimo-bank-reset-tape-cache+ bank #f)
                      (let ((ht (make-hash-table)))
                        (concurrent-table-set! +mimo-bank-reset-tape-cache+ bank ht)
                        ht)))
           (ckey  (cons p-cp lanes))
           (hit   (hash-get bht ckey))
           (pair  (or hit
                      (let* ((nlan  (length lanes))
                             (ents  (vector-ref bank 5))
                             (conc? (and (fx>= p-cp 0)
                                         (let lp ((xs ents))
                                           (if (null? xs) #t
                                             (and (mimo-conc-copy-aligned? (vector-ref (car xs) 2) 0 0)
                                                  (lp (cdr xs)))))))
                             (nd    (if conc?
                                      (let lp ((xs ents) (acc 0))
                                        (if (null? xs) acc
                                          (lp (cdr xs) (fx+ acc (fx* nlan (mimo-conc-copy-rec-count (vector-ref (car xs) 2)))))))
                                      (fx* nlan (length ents))))
                             (tape  (make-u8vector (fx* nd +dev-disp-bytes+) 0))
                             (actual-nd
                               (if conc?
                                 (let lp ((xs ents) (idx 0))
                                   (if (null? xs)
                                     idx
                                     (let* ((e   (car xs))
                                            (lh  (vector-ref e 0))
                                            (bh  (vector-ref e 1))
                                            (esz (vector-ref e 2)))
                                       (let llp ((ls lanes) (cur idx))
                                         (if (null? ls)
                                           (lp (cdr xs) cur)
                                           (let ((b (:- (car ls) :fixnum)))
                                             (llp (cdr ls)
                                                  (mimo-pack-conc-copy-range! tape cur p-cp lh bh esz 0 (* b esz)))))))))
                                 (begin
                                   (let lp ((xs ents) (idx 0))
                                     (when (pair? xs)
                                       (let* ((e   (car xs))
                                              (lh  (vector-ref e 0))
                                              (bh  (vector-ref e 1))
                                              (esz (vector-ref e 2)))
                                         (let llp ((ls lanes) (k 0))
                                           (when (pair? ls)
                                             (let ((b (:- (car ls) :fixnum)))
                                               (pack-gpu-blit-copy-256b! tape (fx+ idx k) lh bh esz 0 (* b esz))
                                               (llp (cdr ls) (fx+ k 1)))))
                                         (lp (cdr xs) (fx+ idx nlan)))))
                                   nd)))
                             (res (cons tape actual-nd)))
                        (hash-put! bht ckey res)
                        res))))
      (let ((tk (gpu-prog-submit-tape! prog (car pair) (cdr pair) 0)))
        (when (fx< tk 0)
          (error "mimo-gdn-bank-reset-lanes!: copy submit failed" tk))
        (gpu-prog-wait-ticket! prog tk)
        (gpu-prog-release-tickets! prog))
      (flmax 0.0 (fl- (%now-ms) t0)))))

(def (%mimo-gdn-bank-broadcast-prefix! prog bank (active-k : :fixnum := 0)) => :void
  (when bank
    (let* ((cap-k (:- (vector-ref bank 0) :fixnum))
           (K     (if (and (fx> active-k 0) (fx< active-k cap-k)) active-k cap-k))
           (lanes (let lp ((b (fx- K 1)) (acc '()))
                    (if (fx< b 0) acc (lp (fx- b 1) (cons b acc))))))
      (%mimo-gdn-bank-reset-lanes! prog bank lanes)))
  (void))

;; Deterministic GPU-buffer-handle signature for banked GDN/PLE rewriter cache keying.
(def (%mimo-gdn-bank-sig bank) => :list
  (map (lambda (e) (vector-ref e 1)) (vector-ref bank 5)))

(def (%mimo-gdn-bank-make-rw-tag (cap-k : :fixnum) prev-tag bank-sig (gdn-mask : :fixnum)) => :list
  (list 'mimo-gdn-bank cap-k prev-tag bank-sig (fxand gdn-mask #xFF)))

(def (%mimo-gdn-bank-install-rewriter! tenc bank mask-box (init-mask : :fixnum := #xFF))
  (let* ((prev    (graph-tape-encoder-op-rewriter tenc))
         (prev-tg (and prev (car prev)))
         (prev-fn (and prev (cdr prev)))
         (K       (:- (vector-ref bank 0) :fixnum))
         (bsig    (%mimo-gdn-bank-sig bank))
         (p-conv  (:- (vector-ref bank 1) :fixnum))
         (p-rec   (:- (vector-ref bank 2) :fixnum))
         (cmap    (vector-ref bank 3))
         (smap    (vector-ref bank 4))
         (p-ple   (if (fx>= (vector-length bank) 9) (:- (vector-ref bank 7) :fixnum) -1))
         (pmap    (if (fx>= (vector-length bank) 9) (vector-ref bank 8) #f))
         (rt-fn   (graph-tape-encoder-runtime-bufs-fn tenc))
         (rw-fn
          (lambda (i op B emit-tg! rem)
            (let ((kind (u32vector-ref op 0))
                  (col  (graph-tape-encoder-patch-col tenc)))
              (cond
                ((and (fx>= B 1) (fx<= B K) (fx= kind +mg-op-ple-gate-conv+) pmap (fx>= p-ple 0))
                 (let ((ent (hash-get pmap i)) (rb (and rt-fn (rt-fn))))
                   (if (not (and ent rb (fx> (vector-length rb) 1))) 0
                     (let* ((bh (vector-ref ent 1)) (tm-h (%h-dev (vector-ref rb 1)))
                            (am (fxand (atomic-box-ref mask-box) #xFF))
                            (wflg (fxarithmetic-shift-left am 1))
                            (bp (emit-tg! p-ple (u32vector-ref op 26) B 1 256 1 1
                                          `((0 ,(%h-dev (u32vector-ref op 1))) (1 ,(%h-dev (u32vector-ref op 2)))
                                            (2 ,(%h-dev (u32vector-ref op 3))) (3 ,(%h-w (u32vector-ref op 9)))
                                            (4 ,(%h-w (u32vector-ref op 10))) (5 ,(%h-w (u32vector-ref op 11)))
                                            (6 ,(%h-w (u32vector-ref op 12))) (7 ,(%h-dev bh)) (8 ,tm-h))
                                          `((9 ,(u32vector-ref op 25)) (10 ,(u32vector-ref op 26)) (11 ,(u32vector-ref op 27))
                                            (12 ,B) (13 ,(u32vector-ref op 33)) (14 ,(u32vector-ref op 20)) (15 ,wflg)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ bp 12) 1)
                         (tape-patch-record-batch-mul! col (fx+ bp 188) 1))
                       1))))
                ((and (fx>= B 1) (fx<= B K) (fx= kind +mg-op-gdn-conv-silu+))
                 (let ((ent (hash-get cmap i)))
                   (if (not ent) 0
                     (let* ((b0   (u32vector-ref op 1))
                            (bh   (vector-ref ent 1))
                            (w0   (u32vector-ref op 9))
                            (n-ch (u32vector-ref op 25))
                            (qstr (fxquotient (u32vector-ref op 37) 4))
                            (am   (fxand (atomic-box-ref mask-box) #xFF))
                            (wflg (fxarithmetic-shift-left am 1))
                            (bc   (emit-tg! p-conv (%cdiv n-ch 256) B 1 256 1 1
                                            `((0 ,(%h-dev b0)) (1 ,(%h-dev bh)) (2 ,(%h-w w0)))
                                            `((3 ,n-ch) (4 ,qstr) (5 ,B) (6 ,wflg)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ bc 12) 1)
                         (tape-patch-record-batch-mul! col (fx+ bc 184) 1))
                       1))))
                ((and (fx>= B 1) (fx<= B K) (fx= kind +mg-op-gdn-recurrence+))
                 (let ((ent (hash-get smap i)))
                   (if (not ent) 0
                     (let* ((b0  (u32vector-ref op 1))
                            (b1  (u32vector-ref op 2))
                            (bh  (vector-ref ent 1))
                            (b3  (u32vector-ref op 4))
                            (w0  (u32vector-ref op 9))
                            (w1  (u32vector-ref op 10))
                            (w2  (u32vector-ref op 11))
                            (nk  (u32vector-ref op 25))
                            (nv  (u32vector-ref op 26))
                            (dk  (u32vector-ref op 27))
                            (ga  (u32vector-ref op 28))
                            (am  (fxand (atomic-box-ref mask-box) #xFF))
                            (gam (fxior (fxand ga 3) 4 (fxarithmetic-shift-left am 8)))
                            (eps (u32vector-ref op 33))
                            (br  (emit-tg! p-rec nv B 1 512 1 1
                                           `((0 ,(%h-dev b0)) (1 ,(%h-dev b1)) (2 ,(%h-w w0))
                                             (3 ,(%h-w w1)) (4 ,(%h-w w2)) (5 ,(%h-dev bh)) (6 ,(%h-dev b3)))
                                           `((7 ,nk) (8 ,nv) (9 ,dk) (10 ,B) (11 ,gam) (12 ,eps)))))
                       (when col
                         (tape-patch-record-batch-mul! col (fx+ br 12) 1)
                         (tape-patch-record-batch-mul! col (fx+ br 188) 1))
                       1))))
                (prev-fn (prev-fn i op B emit-tg! rem))
                (else 0))))))
    (graph-tape-set-op-rewriter!
      tenc (%mimo-gdn-bank-make-rw-tag K prev-tg bsig init-mask) rw-fn)
    (vector prev K prev-tg bsig rw-fn)))

(def (%mimo-gdn-bank-restore-rewriter! tenc rw-handle) => :void
  (let ((prev (if (vector? rw-handle) (vector-ref rw-handle 0) rw-handle)))
    (if prev
      (graph-tape-set-op-rewriter! tenc (car prev) (cdr prev))
      (graph-tape-clear-op-rewriter! tenc)))
  (void))

;; Law 20 Compile-Only `M-Cone` Antichain Wave-Width Pre-Warming.
(def (%mimo-coalescer-prewarm-tapes-impl!
       prog tenc (dyadic-widths : :list) gdn-pool-opt with-mode-fn (full-splitk? : :boolean)) => :fixnum
  (let ((nops (:- (gpu-prog-op-count prog) :fixnum)))
    (if (or (fx<= nops 0) (null? dyadic-widths))
      0
      (let* ((has-rec? (and (gpu-prog-has-recurrent? prog) #t))
             (max-w    (apply fxmax (map (lambda (w) (fxmax 1 (:- w :fixnum))) dyadic-widths)))
             (old-save (gpu-program-wave-save-recur-in? prog))
             (old-ro   (gpu-program-wave-gdn-readonly? prog))
             (run-m    (lambda (rlm? lin? bw pos-h th)
                         (if (procedure? with-mode-fn) (with-mode-fn rlm? lin? bw pos-h th) (th))))
             (compiled 0))
        (let* ((pre-cap (fxmax (if full-splitk? 512 64) (fxmax (gpu-prog-batch-cap prog) max-w)))
               (mh      (let ((m (gpu-program-max-moe-h prog))) (if (fx> m 0) m 4096)))
               (need-mt (if (gpu-program-has-moe? prog) (fx* pre-cap 8 mh 4) 0)))
          (gpu-prog-ensure-batch-capacity! prog pre-cap)
          (when (fx> need-mt (gpu-program-moe-tmp-bytes prog))
            (let ((old (gpu-program-moe-tmp-buf prog)) (nb (gpu-prog-alloc-raw-buf! prog need-mt 1)))
              (set! (gpu-program-moe-tmp-buf prog) nb) (set! (gpu-program-moe-tmp-bytes prog) need-mt)
              (when (fx>= old 0) (gpu-prog-free-buf! prog old)))))
        (let ((rw-hdl #f) (pf-bs '(1 2 4 8 16 32 64)))
          (dynamic-wind
            void
            (lambda ()
              (set! (gpu-program-wave-save-recur-in? prog) #f)
              (set! (gpu-program-wave-gdn-readonly? prog) 0)
              (let ((old-pa (prefill-audit-exact?)))
                (dynamic-wind
                  void
                  (lambda ()
                    (run-m #f #f 64 0
                      (lambda ()
                        (for-each
                          (lambda (pb)
                            (set-prefill-audit-exact! #f)
                            (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops pb 0 #f 0)
                            (set! compiled (fx+ compiled 1))
                            (when full-splitk?
                              (set-prefill-audit-exact! #t)
                              (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops pb 0 #f 0)
                              (set! compiled (fx+ compiled 1))))
                          pf-bs))))
                  (lambda () (set-prefill-audit-exact! old-pa))))
              (for-each
                (lambda (b)
                  (let ((bw (fxmax 1 (:- b :fixnum))))
                    (run-m #t #f bw 256 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 256 #t 0) (set! compiled (fx+ compiled 1))))
                    (when (and full-splitk? (procedure? with-mode-fn))
                      (run-m #t #f bw 1088 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 1088 #t 0) (set! compiled (fx+ compiled 1))))
                      (run-m #t #f bw 1536 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 1536 #t 0) (set! compiled (fx+ compiled 1)))))
                    (when (and (fx= bw 1) (procedure? with-mode-fn))
                      (run-m #t #t 1 256 (lambda () (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops 1 256 #t 0) (set! compiled (fx+ compiled 1)))))))
                dyadic-widths)
              (when (and has-rec? (banked-gdn-pool? gdn-pool-opt) (fx> max-w 1))
                (let-values (((bk _hit?) (banked-gdn-pool-acquire! (:- gdn-pool-opt banked-gdn-pool) prog (fxmin max-w +mimo-bank-max-streams+) %mimo-gdn-bank-alloc %mimo-gdn-bank-free!)))
                  (when bk
                    (run-m #f #f 64 0
                      (lambda ()
                        (set! rw-hdl (%mimo-gdn-bank-install-rewriter! tenc bk (make-atomic-box #xFF) #xFF))
                        (for-each (lambda (b) (let ((bw (fxmax 1 (:- b :fixnum))))
                                                (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 256 #t 0)
                                                (graph-tape-compile-or-patch-concurrent-range! tenc 0 nops bw 256 #f 0)
                                                (set! compiled (fx+ compiled 2))))
                                  dyadic-widths)
                        (%mimo-gdn-bank-restore-rewriter! tenc rw-hdl)
                        (set! rw-hdl #f)))))))
            (lambda ()
              (when rw-hdl (%mimo-gdn-bank-restore-rewriter! tenc rw-hdl))
              (set! (gpu-program-wave-save-recur-in? prog) old-save)
              (set! (gpu-program-wave-gdn-readonly? prog) old-ro))))
        compiled))))
